//! What two connected devices say to each other before and around a transfer:
//! hellos, PIN pairing, security codes, and offers.

use crate::discovery::DiscoveredPeer;
use crate::engine::{
    EngineEvent, SharedState, apply_trust, connect_pinned, is_trusted, note_connected_peer,
};
use crate::error::{EngineError, Result};
use crate::identity::DeviceId;
use crate::offer::recv_offer_files;
use crate::pairing::run_pake_responder;
use crate::store::{KnownDevice, TransferDirection, TransferStatus};
use crate::tls::{export_sas_keying_material, peer_pubkey_from_connection};
use crate::transfer::{
    CancelToken, ProgressSink, ResolvedSendFile, TransferContext, run_receiver, run_sender,
    send_last, unix_now,
};
use crate::transport::{recv_control, send_control};
use ns_proto::{
    CancelReason, Control, DeviceInfo, FileMeta, PROTOCOL_VERSION, RejectReason, commit,
    format_sas_code, sas_code, verify_commit,
};
use rand::RngCore;
use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::oneshot;
use uuid::Uuid;

/// Time allowed for the handshake and `Hello`.
const HELLO_TIMEOUT: Duration = Duration::from_secs(10);
/// Time allowed for a message that the other device sends without asking its user.
const REPLY_TIMEOUT: Duration = Duration::from_secs(30);
/// Time allowed for both users to compare codes.
const CODES_TIMEOUT: Duration = Duration::from_secs(120);
/// Connections kept open for devices that are not verified yet.
const MAX_UNVERIFIED: usize = 32;
const MAX_UNVERIFIED_PER_IP: usize = 4;
/// Code prompts that other devices may have open here at once.
const MAX_CODE_PROMPTS: usize = 3;
/// Offers that one device may have waiting for an answer at once.
const MAX_OFFERS_PER_PEER: usize = 3;

/// The user's answer to a code prompt.
pub(crate) struct CodeAnswer {
    pub(crate) matches: bool,
    pub(crate) trust: bool,
}

pub(crate) struct PendingCodes {
    pub(crate) answer: oneshot::Sender<CodeAnswer>,
    peer_id: DeviceId,
    is_initiator: bool,
}

pub(crate) struct PendingOffer {
    pub(crate) answer: oneshot::Sender<bool>,
    peer_id: DeviceId,
}

/// Limits how many connections devices that are not verified can hold open.
#[derive(Default)]
pub(crate) struct InboundGate {
    open: std::sync::Mutex<HashMap<IpAddr, usize>>,
}

impl InboundGate {
    /// Take a place, or return `None` if too many are taken.
    pub(crate) fn enter(self: &Arc<Self>, ip: IpAddr) -> Option<InboundSlot> {
        let ip = ip.to_canonical();
        let mut open = self.open.lock().expect("gate lock poisoned");
        let here = open.get(&ip).copied().unwrap_or(0);
        if here >= MAX_UNVERIFIED_PER_IP || open.values().sum::<usize>() >= MAX_UNVERIFIED {
            return None;
        }
        open.insert(ip, here + 1);
        Some(InboundSlot {
            gate: self.clone(),
            ip,
        })
    }
}

/// A place in the [`InboundGate`], given back when dropped.
pub(crate) struct InboundSlot {
    gate: Arc<InboundGate>,
    ip: IpAddr,
}

impl Drop for InboundSlot {
    fn drop(&mut self) {
        let mut open = self.gate.open.lock().expect("gate lock poisoned");
        if let Some(count) = open.get_mut(&self.ip) {
            *count -= 1;
            if *count == 0 {
                open.remove(&self.ip);
            }
        }
    }
}

async fn within<T>(
    limit: Duration,
    what: &str,
    step: impl Future<Output = Result<T>>,
) -> Result<T> {
    tokio::time::timeout(limit, step)
        .await
        .unwrap_or_else(|_| Err(EngineError::Transport(format!("{what} timed out"))))
}

/// Read a message that the other device sends without waiting for its user.
async fn next_control(recv: &mut quinn::RecvStream) -> Result<Control> {
    within(REPLY_TIMEOUT, "waiting for a reply", recv_control(recv)).await
}

fn unexpected(expected: &str, got: Control) -> EngineError {
    match got {
        Control::Cancel { reason } => EngineError::from_peer(reason),
        other => EngineError::Protocol(format!("expected {expected}, got {other:?}")),
    }
}

/// What the other side said in its `Hello`.
pub(crate) struct PeerHello {
    pub(crate) device: DeviceInfo,
    trusts_us: Option<bool>,
}

fn parse_hello(msg: Control) -> Result<PeerHello> {
    match msg {
        Control::Hello {
            proto,
            device,
            trusts_peer,
        } if proto == PROTOCOL_VERSION => Ok(PeerHello {
            device,
            trusts_us: trusts_peer,
        }),
        other => Err(EngineError::Protocol(format!(
            "expected Hello v{PROTOCOL_VERSION}, got {other:?}"
        ))),
    }
}

async fn own_hello(state: &SharedState, trusts_peer: Option<bool>) -> Control {
    Control::Hello {
        proto: PROTOCOL_VERSION,
        device: DeviceInfo {
            id: state.identity.device_id().to_string(),
            name: state.device_name.lock().await.clone(),
            model: state.device_model.clone(),
        },
        trusts_peer,
    }
}

/// Open the control stream as the dialing side and swap `Hello`s.
pub(crate) async fn exchange_hello(
    state: &SharedState,
    conn: &quinn::Connection,
    trusts_peer: Option<bool>,
) -> Result<(quinn::SendStream, quinn::RecvStream, PeerHello)> {
    within(HELLO_TIMEOUT, "hello", async {
        let (mut send, mut recv) = conn
            .open_bi()
            .await
            .map_err(|e| EngineError::Transport(format!("open control bi-stream: {e}")))?;
        send_control(&mut send, &own_hello(state, trusts_peer).await).await?;
        let hello = parse_hello(recv_control(&mut recv).await?)?;
        Ok((send, recv, hello))
    })
    .await
}

/// Claim a transfer ID. Returns false if it is already in use.
pub(crate) async fn register_transfer(state: &SharedState, id: Uuid, cancel: &CancelToken) -> bool {
    let mut active = state.active_cancels.lock().await;
    if active.contains_key(&id) {
        return false;
    }
    active.insert(id, cancel.clone());
    true
}

/// Record and report how a transfer ended, and free its ID.
pub(crate) async fn end_transfer(state: &SharedState, transfer_id: Uuid, res: &Result<()>) {
    let (status, error) = match res {
        Ok(()) => (TransferStatus::Completed, None),
        Err(e) => {
            let status = match e {
                EngineError::Cancelled(_) => TransferStatus::Cancelled,
                EngineError::Rejected(_) => TransferStatus::Rejected,
                _ => TransferStatus::Failed,
            };
            let now = Some(unix_now());
            let _ = state.store.update_transfer_status(transfer_id, status, now);
            (status, Some(e.to_string()))
        }
    };
    state.active_cancels.lock().await.remove(&transfer_id);
    let _ = state.events_tx.send(EngineEvent::TransferFinished {
        transfer_id,
        status,
        error,
    });
}

/// Tell the UI that a prompt no longer needs an answer.
fn withdraw_prompt(state: &SharedState, id: Uuid, why: &EngineError) {
    let _ = state.events_tx.send(EngineEvent::TransferFinished {
        transfer_id: id,
        status: TransferStatus::Cancelled,
        error: Some(why.to_string()),
    });
}

fn progress_sink(state: &SharedState) -> ProgressSink {
    let events_tx = state.events_tx.clone();
    Arc::new(move |p| {
        let _ = events_tx.send(EngineEvent::TransferProgress {
            transfer_id: p.transfer_id,
            bytes_done: p.bytes_done,
            total_bytes: p.total_bytes,
            files_done: p.files_done,
            total_files: p.total_files,
            speed_bps: p.speed_bps,
        });
    })
}

/// One connected peer and the control stream shared with it.
struct Session<'a> {
    state: &'a SharedState,
    conn: quinn::Connection,
    send: quinn::SendStream,
    recv: quinn::RecvStream,
    peer_id: DeviceId,
    pubkey: [u8; 32],
    device: DeviceInfo,
}

impl<'a> Session<'a> {
    fn is_trusted(&self) -> bool {
        is_trusted(self.state, &self.peer_id, &self.pubkey)
    }

    /// Add the peer to the known devices, or refresh its details there.
    fn remember(&self) -> Result<()> {
        self.state.store.upsert_device(&KnownDevice {
            id: self.peer_id.clone(),
            pubkey: self.pubkey,
            name: self.device.name.clone(),
            model: self.device.model.clone(),
            trusted: false,
            last_seen: unix_now(),
        })
    }

    async fn cancel(&mut self, reason: CancelReason) {
        send_last(&mut self.send, &Control::Cancel { reason }).await;
    }

    /// Show the code to the user and wait until the users on both sides have
    /// confirmed it. Only then is the peer trusted, if the user here wants to.
    async fn confirm_codes(
        &mut self,
        prompt_id: Uuid,
        nonces: ([u8; 32], [u8; 32]),
        is_initiator: bool,
        cancel: &CancelToken,
    ) -> Result<()> {
        let exporter = export_sas_keying_material(&self.conn)?;
        let sas_code = format_sas_code(sas_code(&exporter, &nonces.0, &nonces.1));

        let (tx, answer) = oneshot::channel();
        if !self.add_code_prompt(prompt_id, tx, is_initiator).await {
            self.cancel(CancelReason::Busy).await;
            return Err(EngineError::Protocol("too many code prompts".into()));
        }
        let _ = self.state.events_tx.send(EngineEvent::SasRequired {
            session_id: prompt_id,
            peer_id: self.peer_id.clone(),
            peer_name: self.device.name.clone(),
            sas_code,
            is_initiator,
        });

        let result = self.await_codes(answer, cancel).await;
        let unanswered = self
            .state
            .pending_sas
            .lock()
            .await
            .remove(&prompt_id)
            .is_some();
        match result {
            Ok(trust) => {
                if trust {
                    apply_trust(self.state, &self.peer_id, true).await?;
                }
                Ok(())
            }
            Err(e) => {
                let reason = match &e {
                    EngineError::Cancelled(_) | EngineError::Pairing(_) => {
                        Some(CancelReason::UserCancelled)
                    }
                    EngineError::SasRejected => Some(CancelReason::SasMismatch),
                    _ => None,
                };
                // An outgoing transfer's prompt closes when the transfer ends.
                if unanswered && !is_initiator {
                    withdraw_prompt(self.state, prompt_id, &e);
                }
                if let Some(reason) = reason {
                    self.cancel(reason).await;
                }
                Err(e)
            }
        }
    }

    async fn add_code_prompt(
        &self,
        id: Uuid,
        answer: oneshot::Sender<CodeAnswer>,
        is_initiator: bool,
    ) -> bool {
        let mut pending = self.state.pending_sas.lock().await;
        if !is_initiator {
            let mut inbound = pending.values().filter(|p| !p.is_initiator);
            if inbound.clone().count() >= MAX_CODE_PROMPTS
                || inbound.any(|p| p.peer_id == self.peer_id)
            {
                return false;
            }
        }
        let prompt = PendingCodes {
            answer,
            peer_id: self.peer_id.clone(),
            is_initiator,
        };
        pending.insert(id, prompt);
        true
    }

    /// Wait for both users. Returns whether the one here wants to trust the peer.
    async fn await_codes(
        &mut self,
        mut answer: oneshot::Receiver<CodeAnswer>,
        cancel: &CancelToken,
    ) -> Result<bool> {
        // Kept across rounds, since giving up on a half-read message loses it.
        let peer_msg = recv_control(&mut self.recv);
        tokio::pin!(peer_msg);
        let timeout = tokio::time::sleep(CODES_TIMEOUT);
        tokio::pin!(timeout);
        let mut trust = None;
        let mut peer_confirmed = false;
        loop {
            if let (Some(trust), true) = (trust, peer_confirmed) {
                return Ok(trust);
            }
            tokio::select! {
                biased;
                msg = &mut peer_msg, if !peer_confirmed => match msg? {
                    Control::SasConfirmed => peer_confirmed = true,
                    other => return Err(unexpected("SasConfirmed", other)),
                },
                _ = cancel.cancelled() => {
                    return Err(EngineError::Cancelled(CancelReason::UserCancelled));
                }
                res = &mut answer, if trust.is_none() => match res {
                    Ok(CodeAnswer { matches: true, trust: wanted }) => {
                        send_control(&mut self.send, &Control::SasConfirmed).await?;
                        trust = Some(wanted);
                    }
                    _ => return Err(EngineError::SasRejected),
                },
                e = self.conn.closed() => {
                    return Err(EngineError::Transport(format!("comparing codes: {e}")));
                }
                _ = &mut timeout => {
                    return Err(EngineError::Pairing("nobody confirmed the codes in time".into()));
                }
            }
        }
    }

    /// Agree on a code as the sending side.
    async fn start_codes(&mut self, prompt_id: Uuid, cancel: &CancelToken) -> Result<()> {
        let mut n_a = [0u8; 32];
        rand::thread_rng().fill_bytes(&mut n_a);
        let hash = commit(&n_a);
        send_control(&mut self.send, &Control::SasCommit { hash }).await?;
        let n_b = match next_control(&mut self.recv).await? {
            Control::SasNonce { nonce } => nonce,
            other => return Err(unexpected("SasNonce", other)),
        };
        send_control(&mut self.send, &Control::SasReveal { nonce: n_a }).await?;
        self.confirm_codes(prompt_id, (n_a, n_b), true, cancel)
            .await
    }

    /// Agree on a code as the receiving side.
    async fn answer_codes(&mut self, hash: [u8; 32]) -> Result<()> {
        let mut n_b = [0u8; 32];
        rand::thread_rng().fill_bytes(&mut n_b);
        send_control(&mut self.send, &Control::SasNonce { nonce: n_b }).await?;
        let n_a = match next_control(&mut self.recv).await? {
            Control::SasReveal { nonce } => nonce,
            other => return Err(unexpected("SasReveal", other)),
        };
        if !verify_commit(&hash, &n_a) {
            self.cancel(CancelReason::ProtocolError).await;
            return Err(EngineError::Protocol(
                "SAS commitment verification failed".into(),
            ));
        }
        self.confirm_codes(Uuid::new_v4(), (n_a, n_b), false, &CancelToken::default())
            .await
    }

    /// Answer a peer that was given this device's PIN.
    async fn answer_pin(&mut self, msg_a: &[u8]) -> Result<()> {
        let Some(pin) = take_pin_attempt(self.state).await else {
            self.cancel(CancelReason::SasMismatch).await;
            return Err(EngineError::Pairing(
                "no active PIN pairing session or max attempts exceeded".into(),
            ));
        };
        within(
            REPLY_TIMEOUT,
            "PIN pairing",
            run_pake_responder(&self.conn, &mut self.send, &mut self.recv, msg_a, &pin),
        )
        .await?;

        // Single-use PIN succeeded: clear session and trust peer.
        // Leave a newer PIN alone if one was generated in the meantime.
        {
            let mut guard = self.state.active_pin.lock().await;
            if guard
                .as_ref()
                .is_some_and(|sess| *sess.normalized_pin == pin)
            {
                *guard = None;
            }
        }
        apply_trust(self.state, &self.peer_id, true).await?;
        let _ = self.state.events_tx.send(EngineEvent::PeerPaired {
            peer_id: self.peer_id.clone(),
            peer_name: self.device.name.clone(),
        });
        Ok(())
    }

    /// Ask the user about an offer, unless it can be accepted without asking,
    /// and receive its files.
    async fn answer_offer(
        mut self,
        transfer_id: Uuid,
        file_count: u32,
        total_bytes: u64,
    ) -> Result<()> {
        let state = self.state;
        let files = match recv_offer_files(&mut self.recv, file_count, total_bytes).await {
            Ok(files) => files,
            Err(e) => {
                if matches!(e, EngineError::Protocol(_)) {
                    self.cancel(CancelReason::ProtocolError).await;
                }
                return Err(e);
            }
        };
        // An ID is only reused to resume, by the device that sent it before.
        if let Some(earlier) = state.store.get_transfer(transfer_id)?
            && (earlier.direction != TransferDirection::Receive || earlier.peer_id != self.peer_id)
        {
            self.cancel(CancelReason::ProtocolError).await;
            return Err(EngineError::Protocol(
                "transfer ID belongs to another transfer".into(),
            ));
        }
        let cancel = CancelToken::default();
        if !register_transfer(state, transfer_id, &cancel).await {
            let reason = RejectReason::Busy;
            send_last(&mut self.send, &Control::Reject { reason }).await;
            return Err(EngineError::Protocol("transfer ID is in use".into()));
        }
        let accepted = self.ask_about_offer(transfer_id, &files, total_bytes).await;
        match accepted {
            Ok(None) => {}
            Ok(Some(reason)) => {
                state.active_cancels.lock().await.remove(&transfer_id);
                send_last(&mut self.send, &Control::Reject { reason }).await;
                let _ = state.events_tx.send(EngineEvent::TransferFinished {
                    transfer_id,
                    status: TransferStatus::Rejected,
                    error: None,
                });
                return Ok(());
            }
            Err(e) => {
                state.active_cancels.lock().await.remove(&transfer_id);
                withdraw_prompt(state, transfer_id, &e);
                return Err(e);
            }
        }

        let _ = state.events_tx.send(EngineEvent::TransferStarted {
            transfer_id,
            peer_name: self.device.name.clone(),
            is_send: false,
        });
        let download_dir = state.download_dir.lock().await.clone();
        let ctx = self.into_transfer(transfer_id, cancel);
        let res = run_receiver(ctx, files, download_dir).await;
        end_transfer(state, transfer_id, &res).await;
        res
    }

    /// Returns why the offer is turned down, or `None` if it is accepted.
    async fn ask_about_offer(
        &self,
        transfer_id: Uuid,
        files: &[FileMeta],
        total_bytes: u64,
    ) -> Result<Option<RejectReason>> {
        let peer_trusted = self.is_trusted();
        if peer_trusted && *self.state.auto_accept_trusted.lock().await {
            return Ok(None);
        }
        let (tx, rx) = oneshot::channel();
        {
            let mut pending = self.state.pending_offers.lock().await;
            let waiting = pending.values().filter(|o| o.peer_id == self.peer_id);
            if waiting.count() >= MAX_OFFERS_PER_PEER {
                return Ok(Some(RejectReason::Busy));
            }
            let offer = PendingOffer {
                answer: tx,
                peer_id: self.peer_id.clone(),
            };
            pending.insert(transfer_id, offer);
        }
        let _ = self.state.events_tx.send(EngineEvent::IncomingOffer {
            transfer_id,
            peer_id: self.peer_id.clone(),
            peer_name: self.device.name.clone(),
            files: files.to_vec(),
            total_bytes,
            peer_trusted,
        });
        tokio::select! {
            res = rx => Ok(match res {
                Ok(true) => None,
                _ => Some(RejectReason::Declined),
            }),
            _ = self.conn.closed() => {
                self.state.pending_offers.lock().await.remove(&transfer_id);
                Err(EngineError::Cancelled(CancelReason::UserCancelled))
            }
        }
    }

    fn into_transfer(self, transfer_id: Uuid, cancel: CancelToken) -> TransferContext {
        TransferContext {
            conn: self.conn,
            ctrl_send: self.send,
            ctrl_recv: self.recv,
            transfer_id,
            peer_id: self.peer_id,
            peer_name: self.device.name,
            store: self.state.store.clone(),
            cancel,
            thermal_throttled: self.state.thermal_throttled.clone(),
            on_progress: progress_sink(self.state),
        }
    }
}

/// Use up one attempt at the active PIN, and return the PIN if there was one left.
async fn take_pin_attempt(state: &SharedState) -> Option<String> {
    let mut guard = state.active_pin.lock().await;
    let sess = guard.as_mut()?;
    if unix_now() > sess.expires_at || sess.attempts_left == 0 {
        *guard = None;
        return None;
    }
    sess.attempts_left -= 1;
    let pin = (*sess.normalized_pin).clone();
    if sess.attempts_left == 0 {
        *guard = None;
    }
    Some(pin)
}

pub(crate) async fn run_outbound_session(
    state: &SharedState,
    peer: DiscoveredPeer,
    files: Vec<(FileMeta, ResolvedSendFile)>,
    transfer_id: Uuid,
    cancel: CancelToken,
) -> Result<()> {
    let prepare = async {
        let conn = connect_pinned(state, &peer).await?;
        let trusted = is_trusted(state, &peer.id, &peer.pubkey);
        let (send, recv, hello) = exchange_hello(state, &conn, Some(trusted)).await?;
        note_connected_peer(state, &conn, peer.pubkey, &hello.device).await;
        let session = Session {
            state,
            conn,
            send,
            recv,
            peer_id: peer.id.clone(),
            pubkey: peer.pubkey,
            device: hello.device,
        };
        session.remember()?;
        Ok::<_, EngineError>((session, trusted && hello.trusts_us != Some(false)))
    };
    let (mut session, both_trust) = tokio::select! {
        _ = cancel.cancelled() => {
            return Err(EngineError::Cancelled(CancelReason::UserCancelled));
        }
        res = prepare => res?,
    };

    // Trust can be one-way: scanning a code trusts the device that showed it,
    // which cannot tell who scanned it and would refuse an offer without codes.
    if !both_trust {
        session.start_codes(transfer_id, &cancel).await?;
    }
    run_sender(session.into_transfer(transfer_id, cancel), files).await
}

pub(crate) async fn handle_inbound_connection(
    state: Arc<SharedState>,
    incoming: quinn::Incoming,
    slot: InboundSlot,
) -> Result<()> {
    let state = &*state;
    let mut session = within(HELLO_TIMEOUT, "hello", accept_hello(state, incoming)).await?;

    // Next control frame is `PakeInit` (PIN pairing), `SasCommit` (codes needed),
    // or `Offer`. A greeting ends here, and is no reason to save the device.
    let mut msg = next_control(&mut session.recv).await?;
    session.remember()?;
    match msg {
        Control::PakeInit { msg } => return session.answer_pin(&msg).await,
        Control::SasCommit { hash } => {
            session.answer_codes(hash).await?;
            msg = next_control(&mut session.recv).await?;
        }
        _ if !session.is_trusted() => {
            session.cancel(CancelReason::ProtocolError).await;
            return Err(EngineError::Protocol(
                "untrusted peer attempted to skip SAS verification".into(),
            ));
        }
        _ => {}
    }
    drop(slot);

    match msg {
        Control::Offer {
            transfer_id,
            file_count,
            total_bytes,
        } => {
            session
                .answer_offer(transfer_id, file_count, total_bytes)
                .await
        }
        other => Err(unexpected("Offer", other)),
    }
}

/// Complete the handshake with a peer that connected and swap `Hello`s.
async fn accept_hello(state: &SharedState, incoming: quinn::Incoming) -> Result<Session<'_>> {
    let conn = incoming
        .await
        .map_err(|e| EngineError::Transport(format!("accept quic conn: {e}")))?;
    let pubkey = peer_pubkey_from_connection(&conn)?;
    let peer_id = DeviceId::from_pubkey(&pubkey);

    // Reject if we already know this DeviceId under a different public key.
    if let Some(known) = state.store.get_device(&peer_id)?
        && known.pubkey != pubkey
    {
        conn.close(1u32.into(), b"key mismatch");
        return Err(EngineError::PeerKeyMismatch {
            expected: hex::encode(known.pubkey),
            actual: hex::encode(pubkey),
        });
    }

    let (mut send, mut recv) = conn
        .accept_bi()
        .await
        .map_err(|e| EngineError::Transport(format!("accept control bi-stream: {e}")))?;
    let device = parse_hello(recv_control(&mut recv).await?)?.device;
    // List the peer before anything else can fail: it is evidently nearby, even
    // if mDNS never showed it.
    note_connected_peer(state, &conn, pubkey, &device).await;
    let trusted = is_trusted(state, &peer_id, &pubkey);
    send_control(&mut send, &own_hello(state, Some(trusted)).await).await?;
    Ok(Session {
        state,
        conn,
        send,
        recv,
        peer_id,
        pubkey,
        device,
    })
}

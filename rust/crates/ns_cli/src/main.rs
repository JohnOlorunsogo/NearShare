use anyhow::{Context, Result};
use clap::{Parser, Subcommand};
use ns_core::{DeviceId, Engine, EngineConfig, EngineEvent};
use rand::RngCore;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tracing::info;

#[derive(Parser)]
#[command(
    name = "ns_cli",
    about = "Headless Near Share peer for testing and CLI transfers"
)]
struct Cli {
    /// Device display name advertised over mDNS.
    #[arg(long, default_value = "NearShare CLI")]
    name: String,

    /// Directory for SQLite database and identity seed.
    #[arg(long)]
    data_dir: Option<PathBuf>,

    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand)]
enum Commands {
    /// Listen for incoming transfers on the local network.
    Listen {
        /// Directory where received files are saved.
        #[arg(long, default_value = "./received")]
        dir: PathBuf,

        /// Automatically confirm SAS and accept all incoming transfers (for automated testing).
        #[arg(long)]
        auto_accept: bool,
    },
    /// Discover nearby peers over mDNS.
    Peers {
        /// How many seconds to scan.
        #[arg(long, default_value_t = 5)]
        timeout: u64,
    },
    /// Send one or more files to a discovered peer.
    Send {
        /// Target peer's DeviceId.
        peer_id: String,

        /// File paths to send.
        #[arg(required = true)]
        files: Vec<PathBuf>,

        /// Automatically confirm SAS (for scripted tests).
        #[arg(long)]
        auto_confirm: bool,

        /// Seconds to wait for mDNS discovery of the target peer.
        #[arg(long, default_value_t = 10)]
        discover_timeout: u64,
    },
}

fn load_or_create_seed(data_dir: &Path) -> Result<[u8; 32]> {
    std::fs::create_dir_all(data_dir)?;
    let seed_path = data_dir.join("seed.bin");
    if seed_path.exists() {
        let bytes = std::fs::read(&seed_path)?;
        if bytes.len() == 32 {
            let mut seed = [0u8; 32];
            seed.copy_from_slice(&bytes);
            return Ok(seed);
        }
    }
    let mut seed = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut seed);
    std::fs::write(&seed_path, seed)?;
    Ok(seed)
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .init();

    let cli = Cli::parse();
    let data_dir = cli
        .data_dir
        .unwrap_or_else(|| std::env::temp_dir().join("near_share_cli"));
    let seed = load_or_create_seed(&data_dir)?;

    match cli.command {
        Commands::Listen { dir, auto_accept } => {
            let engine = Engine::start(EngineConfig {
                seed,
                device_name: cli.name,
                device_model: std::env::consts::OS.to_string(),
                data_dir,
                download_dir: dir.clone(),
                enable_mdns: true,
                auto_accept_trusted: auto_accept,
                bind_port: 0,
            })
            .await?;

            println!(
                "Listening as {} (id: {}, port: {}) -> saving to {}",
                engine.device_id(),
                engine.device_id(),
                engine.local_port(),
                dir.display()
            );

            let mut rx = engine.subscribe();
            loop {
                tokio::select! {
                    _ = tokio::signal::ctrl_c() => {
                        println!("\nShutting down...");
                        break;
                    }
                    ev = rx.recv() => {
                        let Ok(ev) = ev else { continue };
                        match ev {
                            EngineEvent::PeerFound(p) => {
                                info!(id = %p.id, name = %p.name, "peer found");
                            }
                            EngineEvent::SasRequired { session_id, peer_name, sas_code, .. } => {
                                println!("[SAS] Peer '{peer_name}' code: {sas_code}");
                                if auto_accept {
                                    let _ = engine.confirm_sas(session_id, true, true).await;
                                } else {
                                    println!("Confirming SAS automatically in CLI (pass --auto-accept for non-interactive)");
                                    let _ = engine.confirm_sas(session_id, true, false).await;
                                }
                            }
                            EngineEvent::IncomingOffer { transfer_id, peer_name, files, total_bytes, .. } => {
                                println!(
                                    "[OFFER] {transfer_id} from '{peer_name}': {} file(s), {total_bytes} bytes",
                                    files.len()
                                );
                                let _ = engine.respond_offer(transfer_id, true).await;
                            }
                            EngineEvent::TransferProgress { transfer_id, bytes_done, total_bytes, speed_bps, .. } => {
                                let pct = (bytes_done * 100).checked_div(total_bytes).unwrap_or(100);
                                println!("[PROGRESS] {transfer_id}: {pct}% ({bytes_done}/{total_bytes} B, {} KB/s)", speed_bps / 1024);
                            }
                            EngineEvent::TransferFinished { transfer_id, status, error } => {
                                println!("[DONE] {transfer_id}: {status:?} (err: {error:?})");
                            }
                            EngineEvent::TransferStarted { transfer_id, peer_name, .. } => {
                                println!("[START] {transfer_id} with '{peer_name}'");
                            }
                            EngineEvent::PeerLost(id) => {
                                info!(%id, "peer lost");
                            }
                            EngineEvent::PeerPaired { peer_id, peer_name } => {
                                println!("[PAIRED] Trusted '{peer_name}' ({peer_id})");
                            }
                        }
                    }
                }
            }
            engine.shutdown().await;
        }
        Commands::Peers { timeout } => {
            let engine = Engine::start(EngineConfig {
                seed,
                device_name: cli.name,
                device_model: std::env::consts::OS.to_string(),
                data_dir,
                download_dir: std::env::temp_dir().join("near_share_cli_rx"),
                enable_mdns: true,
                auto_accept_trusted: false,
                bind_port: 0,
            })
            .await?;

            println!("Scanning for {timeout}s...");
            tokio::time::sleep(Duration::from_secs(timeout)).await;
            let peers = engine.nearby_peers().await;
            if peers.is_empty() {
                println!("No peers discovered.");
            } else {
                for p in peers {
                    println!("{}  {} ({})  {:?}", p.id, p.name, p.model, p.addrs);
                }
            }
            engine.shutdown().await;
        }
        Commands::Send {
            peer_id,
            files,
            auto_confirm,
            discover_timeout,
        } => {
            let engine = Engine::start(EngineConfig {
                seed,
                device_name: cli.name,
                device_model: std::env::consts::OS.to_string(),
                data_dir,
                download_dir: std::env::temp_dir().join("near_share_cli_rx"),
                enable_mdns: true,
                auto_accept_trusted: false,
                bind_port: 0,
            })
            .await?;

            let target = DeviceId(peer_id);
            let mut rx = engine.subscribe();

            // Wait until target peer is discovered.
            let deadline = tokio::time::Instant::now() + Duration::from_secs(discover_timeout);
            loop {
                if engine.nearby_peers().await.iter().any(|p| p.id == target) {
                    break;
                }
                if tokio::time::Instant::now() >= deadline {
                    anyhow::bail!("timed out waiting to discover peer {target}");
                }
                tokio::time::sleep(Duration::from_millis(200)).await;
            }

            let tid = engine
                .send(target, files)
                .await
                .context("failed to start send")?;
            println!("Sending transfer {tid}...");

            while let Ok(ev) = rx.recv().await {
                match ev {
                    EngineEvent::SasRequired {
                        session_id,
                        peer_name,
                        sas_code,
                        ..
                    } => {
                        println!("[SAS] Verify code with '{peer_name}': {sas_code}");
                        if auto_confirm {
                            engine.confirm_sas(session_id, true, true).await?;
                        } else {
                            engine.confirm_sas(session_id, true, false).await?;
                        }
                    }
                    EngineEvent::TransferProgress {
                        transfer_id,
                        bytes_done,
                        total_bytes,
                        speed_bps,
                        ..
                    } if transfer_id == tid => {
                        let pct = (bytes_done * 100).checked_div(total_bytes).unwrap_or(100);
                        println!(
                            "[PROGRESS] {pct}% ({bytes_done}/{total_bytes} B, {} KB/s)",
                            speed_bps / 1024
                        );
                    }
                    EngineEvent::TransferFinished {
                        transfer_id,
                        status,
                        error,
                    } if transfer_id == tid => {
                        println!("[FINISHED] {status:?} (err: {error:?})");
                        break;
                    }
                    _ => {}
                }
            }
            engine.shutdown().await;
        }
    }

    Ok(())
}

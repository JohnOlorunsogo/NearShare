use crate::error::Result;
use crate::identity::DeviceId;
use rusqlite::{Connection, OptionalExtension, params};
use std::path::Path;
use std::sync::{Arc, Mutex};
use uuid::Uuid;

const SCHEMA_VERSION: i64 = 2;

/// Direction of a file transfer relative to the local device.
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum TransferDirection {
    Send,
    Receive,
}

impl TransferDirection {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Send => "send",
            Self::Receive => "receive",
        }
    }

    fn parse(s: &str) -> Self {
        match s {
            "send" => Self::Send,
            _ => Self::Receive,
        }
    }
}

/// Lifecycle status of a transfer or individual file.
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum TransferStatus {
    Pending,
    InProgress,
    Completed,
    Cancelled,
    Failed,
    Rejected,
}

impl TransferStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::InProgress => "in_progress",
            Self::Completed => "completed",
            Self::Cancelled => "cancelled",
            Self::Failed => "failed",
            Self::Rejected => "rejected",
        }
    }

    fn parse(s: &str) -> Self {
        match s {
            "pending" => Self::Pending,
            "in_progress" => Self::InProgress,
            "completed" => Self::Completed,
            "cancelled" => Self::Cancelled,
            "rejected" => Self::Rejected,
            _ => Self::Failed,
        }
    }
}

/// Persisted record of a known / trusted device.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct KnownDevice {
    pub id: DeviceId,
    pub pubkey: [u8; 32],
    pub name: String,
    pub model: String,
    pub trusted: bool,
    pub last_seen: i64,
}

/// Persisted record of a single file within a transfer.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct TransferFileRecord {
    pub transfer_id: Uuid,
    pub file_id: u32,
    pub name: String,
    pub size: u64,
    pub path: String,
    pub bytes_done: u64,
    pub blake3: Option<[u8; 32]>,
    pub status: TransferStatus,
}

/// Persisted record of a transfer session and its files.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct TransferRecord {
    pub id: Uuid,
    pub peer_id: DeviceId,
    pub peer_name: String,
    pub direction: TransferDirection,
    pub status: TransferStatus,
    pub created_at: i64,
    pub finished_at: Option<i64>,
    pub total_bytes: u64,
    pub files: Vec<TransferFileRecord>,
}

/// Thread-safe SQLite store for trusted devices, transfer history, and resume checkpoints.
#[derive(Clone)]
pub struct Store {
    conn: Arc<Mutex<Connection>>,
}

impl Store {
    /// Open or create the SQLite database at `path` and run migrations.
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let conn = Connection::open(path)?;
        Self::init(conn)
    }

    /// Open an in-memory SQLite database (useful for tests).
    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory()?;
        Self::init(conn)
    }

    fn init(conn: Connection) -> Result<Self> {
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "foreign_keys", "ON")?;

        let current_version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if current_version < SCHEMA_VERSION {
            conn.execute_batch(
                "
                CREATE TABLE IF NOT EXISTS devices (
                    id TEXT PRIMARY KEY,
                    pubkey BLOB NOT NULL,
                    name TEXT NOT NULL,
                    model TEXT NOT NULL,
                    trusted INTEGER NOT NULL DEFAULT 0,
                    last_seen INTEGER NOT NULL
                );

                CREATE TABLE IF NOT EXISTS transfers (
                    id TEXT PRIMARY KEY,
                    peer_id TEXT NOT NULL,
                    peer_name TEXT NOT NULL,
                    direction TEXT NOT NULL,
                    status TEXT NOT NULL,
                    created_at INTEGER NOT NULL,
                    finished_at INTEGER,
                    total_bytes INTEGER NOT NULL
                );

                CREATE TABLE IF NOT EXISTS transfer_files (
                    transfer_id TEXT NOT NULL,
                    file_id INTEGER NOT NULL,
                    name TEXT NOT NULL,
                    size INTEGER NOT NULL,
                    path TEXT NOT NULL,
                    bytes_done INTEGER NOT NULL DEFAULT 0,
                    blake3 BLOB,
                    status TEXT NOT NULL,
                    PRIMARY KEY (transfer_id, file_id),
                    FOREIGN KEY (transfer_id) REFERENCES transfers(id) ON DELETE CASCADE
                );

                CREATE TABLE IF NOT EXISTS device_aliases (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_transfers_created_at ON transfers(created_at DESC);
                ",
            )?;
            conn.pragma_update(None, "user_version", SCHEMA_VERSION)?;
        }

        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
        })
    }

    /// Add a device, or update what a known one says about itself. Never changes
    /// whether a known device is trusted: the caller's copy may be out of date.
    pub fn upsert_device(&self, device: &KnownDevice) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "INSERT INTO devices (id, pubkey, name, model, trusted, last_seen)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               model = excluded.model,
               last_seen = excluded.last_seen",
            params![
                device.id.as_str(),
                device.pubkey.as_slice(),
                device.name,
                device.model,
                i32::from(device.trusted),
                device.last_seen,
            ],
        )?;
        Ok(())
    }

    pub fn get_device(&self, id: &DeviceId) -> Result<Option<KnownDevice>> {
        let conn = self.conn.lock().expect("store lock poisoned");
        let row = conn
            .query_row(
                "SELECT d.id, d.pubkey, COALESCE(a.name, d.name), d.model, d.trusted, d.last_seen
                 FROM devices d LEFT JOIN device_aliases a ON a.id = d.id WHERE d.id = ?1",
                params![id.as_str()],
                |r| {
                    let id_str: String = r.get(0)?;
                    let pubkey_vec: Vec<u8> = r.get(1)?;
                    let mut pubkey = [0u8; 32];
                    if pubkey_vec.len() == 32 {
                        pubkey.copy_from_slice(&pubkey_vec);
                    }
                    Ok(KnownDevice {
                        id: DeviceId(id_str),
                        pubkey,
                        name: r.get(2)?,
                        model: r.get(3)?,
                        trusted: r.get::<_, i32>(4)? != 0,
                        last_seen: r.get(5)?,
                    })
                },
            )
            .optional()?;
        Ok(row)
    }

    pub fn set_trusted(&self, id: &DeviceId, trusted: bool) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "UPDATE devices SET trusted = ?1 WHERE id = ?2",
            params![i32::from(trusted), id.as_str()],
        )?;
        Ok(())
    }

    /// Store a user-chosen name. Kept apart from `devices.name`, which is
    /// overwritten with the peer's own name on every connection.
    pub fn rename_device(&self, id: &DeviceId, name: &str) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "INSERT INTO device_aliases (id, name) VALUES (?1, ?2)
             ON CONFLICT(id) DO UPDATE SET name = excluded.name",
            params![id.as_str(), name],
        )?;
        Ok(())
    }

    /// Delete a device, its trust and its user-chosen name. Returns the name
    /// the device gives itself, if it was known.
    pub fn forget_device(&self, id: &DeviceId) -> Result<Option<String>> {
        let mut conn = self.conn.lock().expect("store lock poisoned");
        let tx = conn.transaction()?;
        let name = tx
            .query_row(
                "SELECT name FROM devices WHERE id = ?1",
                params![id.as_str()],
                |r| r.get(0),
            )
            .optional()?;
        tx.execute(
            "DELETE FROM device_aliases WHERE id = ?1",
            params![id.as_str()],
        )?;
        tx.execute("DELETE FROM devices WHERE id = ?1", params![id.as_str()])?;
        tx.commit()?;
        Ok(name)
    }

    /// The user-chosen name for a device, if one was set.
    pub fn device_alias(&self, id: &DeviceId) -> Result<Option<String>> {
        let conn = self.conn.lock().expect("store lock poisoned");
        Ok(conn
            .query_row(
                "SELECT name FROM device_aliases WHERE id = ?1",
                params![id.as_str()],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// Mark transfers left unfinished by a previous process as failed. Resume
    /// uses the partial files, not this status, so it still works afterwards.
    pub fn fail_unfinished_transfers(&self, now: i64) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "UPDATE transfers SET status = ?1, finished_at = ?2
             WHERE status IN (?3, ?4)",
            params![
                TransferStatus::Failed.as_str(),
                now,
                TransferStatus::Pending.as_str(),
                TransferStatus::InProgress.as_str(),
            ],
        )?;
        Ok(())
    }

    pub fn list_devices(&self) -> Result<Vec<KnownDevice>> {
        let conn = self.conn.lock().expect("store lock poisoned");
        let mut stmt = conn.prepare(
            "SELECT d.id, d.pubkey, COALESCE(a.name, d.name), d.model, d.trusted, d.last_seen
             FROM devices d LEFT JOIN device_aliases a ON a.id = d.id
             ORDER BY d.trusted DESC, d.last_seen DESC",
        )?;
        let rows = stmt.query_map([], |r| {
            let id_str: String = r.get(0)?;
            let pubkey_vec: Vec<u8> = r.get(1)?;
            let mut pubkey = [0u8; 32];
            if pubkey_vec.len() == 32 {
                pubkey.copy_from_slice(&pubkey_vec);
            }
            Ok(KnownDevice {
                id: DeviceId(id_str),
                pubkey,
                name: r.get(2)?,
                model: r.get(3)?,
                trusted: r.get::<_, i32>(4)? != 0,
                last_seen: r.get(5)?,
            })
        })?;
        let mut out = Vec::new();
        for item in rows {
            out.push(item?);
        }
        Ok(out)
    }

    pub fn create_transfer(&self, record: &TransferRecord) -> Result<()> {
        let mut conn = self.conn.lock().expect("store lock poisoned");
        let tx = conn.transaction()?;
        tx.execute(
            "INSERT OR REPLACE INTO transfers
             (id, peer_id, peer_name, direction, status, created_at, finished_at, total_bytes)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                record.id.to_string(),
                record.peer_id.as_str(),
                record.peer_name,
                record.direction.as_str(),
                record.status.as_str(),
                record.created_at,
                record.finished_at,
                record.total_bytes as i64,
            ],
        )?;
        for f in &record.files {
            tx.execute(
                "INSERT OR REPLACE INTO transfer_files
                 (transfer_id, file_id, name, size, path, bytes_done, blake3, status)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                params![
                    f.transfer_id.to_string(),
                    f.file_id as i64,
                    f.name,
                    f.size as i64,
                    f.path,
                    f.bytes_done as i64,
                    f.blake3.as_ref().map(|b| b.as_slice()),
                    f.status.as_str(),
                ],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn update_transfer_status(
        &self,
        id: Uuid,
        status: TransferStatus,
        finished_at: Option<i64>,
    ) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "UPDATE transfers SET status = ?1, finished_at = COALESCE(?2, finished_at) WHERE id = ?3",
            params![status.as_str(), finished_at, id.to_string()],
        )?;
        Ok(())
    }

    pub fn update_file_progress(
        &self,
        transfer_id: Uuid,
        file_id: u32,
        bytes_done: u64,
        status: TransferStatus,
        blake3: Option<[u8; 32]>,
    ) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "UPDATE transfer_files
             SET bytes_done = ?1, status = ?2, blake3 = COALESCE(?3, blake3)
             WHERE transfer_id = ?4 AND file_id = ?5",
            params![
                bytes_done as i64,
                status.as_str(),
                blake3.as_ref().map(|b| b.as_slice()),
                transfer_id.to_string(),
                file_id as i64,
            ],
        )?;
        Ok(())
    }

    /// Record where a received file was finally saved.
    pub fn set_file_path(&self, transfer_id: Uuid, file_id: u32, path: &Path) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "UPDATE transfer_files SET path = ?1 WHERE transfer_id = ?2 AND file_id = ?3",
            params![
                path.to_string_lossy(),
                transfer_id.to_string(),
                file_id as i64
            ],
        )?;
        Ok(())
    }

    pub fn get_transfer(&self, id: Uuid) -> Result<Option<TransferRecord>> {
        let conn = self.conn.lock().expect("store lock poisoned");
        let transfer = conn
            .query_row(
                "SELECT id, peer_id, peer_name, direction, status, created_at, finished_at, total_bytes
                 FROM transfers WHERE id = ?1",
                params![id.to_string()],
                |r| {
                    let id_str: String = r.get(0)?;
                    Ok(TransferRecord {
                        id: Uuid::parse_str(&id_str).unwrap_or(id),
                        peer_id: DeviceId(r.get(1)?),
                        peer_name: r.get(2)?,
                        direction: TransferDirection::parse(&r.get::<_, String>(3)?),
                        status: TransferStatus::parse(&r.get::<_, String>(4)?),
                        created_at: r.get(5)?,
                        finished_at: r.get(6)?,
                        total_bytes: r.get::<_, i64>(7)? as u64,
                        files: Vec::new(),
                    })
                },
            )
            .optional()?;

        let Some(mut rec) = transfer else {
            return Ok(None);
        };
        rec.files = Self::load_files(&conn, rec.id)?;
        Ok(Some(rec))
    }

    /// Forget every transfer that has ended. Received files are not touched.
    pub fn clear_history(&self) -> Result<()> {
        let conn = self.conn.lock().expect("store lock poisoned");
        conn.execute(
            "DELETE FROM transfers WHERE status NOT IN (?1, ?2)",
            params![
                TransferStatus::Pending.as_str(),
                TransferStatus::InProgress.as_str(),
            ],
        )?;
        Ok(())
    }

    pub fn list_history(&self, limit: u32) -> Result<Vec<TransferRecord>> {
        let conn = self.conn.lock().expect("store lock poisoned");
        let mut stmt = conn.prepare(
            "SELECT id, peer_id, peer_name, direction, status, created_at, finished_at, total_bytes
             FROM transfers ORDER BY created_at DESC LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], |r| {
            let id_str: String = r.get(0)?;
            Ok(TransferRecord {
                id: Uuid::parse_str(&id_str).unwrap_or_else(|_| Uuid::nil()),
                peer_id: DeviceId(r.get(1)?),
                peer_name: r.get(2)?,
                direction: TransferDirection::parse(&r.get::<_, String>(3)?),
                status: TransferStatus::parse(&r.get::<_, String>(4)?),
                created_at: r.get(5)?,
                finished_at: r.get(6)?,
                total_bytes: r.get::<_, i64>(7)? as u64,
                files: Vec::new(),
            })
        })?;
        let mut out = Vec::new();
        for item in rows {
            let mut rec = item?;
            rec.files = Self::load_files(&conn, rec.id)?;
            out.push(rec);
        }
        Ok(out)
    }

    fn load_files(conn: &Connection, transfer_id: Uuid) -> Result<Vec<TransferFileRecord>> {
        let mut stmt = conn.prepare(
            "SELECT file_id, name, size, path, bytes_done, blake3, status
             FROM transfer_files WHERE transfer_id = ?1 ORDER BY file_id ASC",
        )?;
        let rows = stmt.query_map(params![transfer_id.to_string()], |r| {
            let hash_opt: Option<Vec<u8>> = r.get(5)?;
            let blake3 = hash_opt.and_then(|v| v.try_into().ok());
            Ok(TransferFileRecord {
                transfer_id,
                file_id: r.get::<_, i64>(0)? as u32,
                name: r.get(1)?,
                size: r.get::<_, i64>(2)? as u64,
                path: r.get(3)?,
                bytes_done: r.get::<_, i64>(4)? as u64,
                blake3,
                status: TransferStatus::parse(&r.get::<_, String>(6)?),
            })
        })?;
        let mut out = Vec::new();
        for item in rows {
            out.push(item?);
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn devices_and_transfers_persist_and_update() {
        let store = Store::open_in_memory().unwrap();
        let dev_id = DeviceId("abc123".into());
        let dev = KnownDevice {
            id: dev_id.clone(),
            pubkey: [9u8; 32],
            name: "Pixel".into(),
            model: "Pixel 9".into(),
            trusted: false,
            last_seen: 1000,
        };
        store.upsert_device(&dev).unwrap();
        assert!(!store.get_device(&dev_id).unwrap().unwrap().trusted);

        store.set_trusted(&dev_id, true).unwrap();
        assert!(store.get_device(&dev_id).unwrap().unwrap().trusted);

        // Seeing the device again changes trust in neither direction.
        store.upsert_device(&dev).unwrap();
        assert!(store.get_device(&dev_id).unwrap().unwrap().trusted);
        store.set_trusted(&dev_id, false).unwrap();
        store
            .upsert_device(&KnownDevice {
                trusted: true,
                ..dev.clone()
            })
            .unwrap();
        assert!(!store.get_device(&dev_id).unwrap().unwrap().trusted);

        let tid = Uuid::new_v4();
        let rec = TransferRecord {
            id: tid,
            peer_id: dev_id,
            peer_name: "Pixel".into(),
            direction: TransferDirection::Receive,
            status: TransferStatus::InProgress,
            created_at: 2000,
            finished_at: None,
            total_bytes: 1024,
            files: vec![TransferFileRecord {
                transfer_id: tid,
                file_id: 0,
                name: "a.bin".into(),
                size: 1024,
                path: "/tmp/a.bin".into(),
                bytes_done: 512,
                blake3: None,
                status: TransferStatus::InProgress,
            }],
        };
        store.create_transfer(&rec).unwrap();
        store
            .update_file_progress(tid, 0, 1024, TransferStatus::Completed, Some([5u8; 32]))
            .unwrap();
        store
            .update_transfer_status(tid, TransferStatus::Completed, Some(2005))
            .unwrap();

        let loaded = store.get_transfer(tid).unwrap().unwrap();
        assert_eq!(loaded.status, TransferStatus::Completed);
        assert_eq!(loaded.files[0].bytes_done, 1024);
        assert_eq!(loaded.files[0].blake3, Some([5u8; 32]));
        assert_eq!(store.list_history(10).unwrap().len(), 1);
    }
}

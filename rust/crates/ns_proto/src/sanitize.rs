/// Maximum UTF-8 byte length for a sanitized filename.
const MAX_FILENAME_BYTES: usize = 200;

/// Windows reserved device filenames (case-insensitive, with or without extension).
const WINDOWS_RESERVED: &[&str] = &[
    "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8",
    "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
];

/// Sanitize an untrusted peer-supplied filename so it is safe to write inside a
/// local download directory on macOS, Linux, Windows, Android, and iOS.
///
/// Guarantees:
/// - No path separators (`/` or `\`) or path traversal (`..`).
/// - No NUL or ASCII control characters.
/// - No Windows reserved device names (`CON`, `NUL`, `COM1`, etc.).
/// - Non-empty and bounded to `MAX_FILENAME_BYTES` UTF-8 bytes.
pub fn sanitize_filename(raw: &str) -> String {
    // 1. Take only the last path segment across both POSIX and Windows separators.
    let leaf = raw
        .rsplit(['/', '\\'])
        .find(|seg| !seg.is_empty())
        .unwrap_or("");

    // 2. Replace control characters and Windows-forbidden characters with '_'.
    let mut cleaned: String = leaf
        .chars()
        .filter(|&c| c != '\0')
        .map(|c| {
            if c.is_control() || matches!(c, '<' | '>' | ':' | '"' | '|' | '?' | '*') {
                '_'
            } else {
                c
            }
        })
        .collect();

    // 3. Trim leading/trailing whitespace and trailing dots (invalid on Windows).
    cleaned = cleaned.trim().trim_end_matches('.').to_string();

    // 4. Reject "." or ".." or leading dots-only names.
    if cleaned.is_empty() || cleaned == "." || cleaned == ".." || cleaned.chars().all(|c| c == '.')
    {
        return "unnamed".to_string();
    }

    // Strip any leading ".." prefix just in case.
    while cleaned.starts_with("..") {
        cleaned = cleaned.trim_start_matches('.').to_string();
    }
    if cleaned.is_empty() {
        return "unnamed".to_string();
    }

    // 5. Prefix Windows reserved stems (e.g. "CON.txt" -> "_CON.txt").
    let stem = cleaned.split('.').next().unwrap_or("");
    if WINDOWS_RESERVED
        .iter()
        .any(|r| r.eq_ignore_ascii_case(stem))
    {
        cleaned.insert(0, '_');
    }

    // 6. Truncate safely on UTF-8 char boundaries while preserving short extensions.
    if cleaned.len() > MAX_FILENAME_BYTES {
        cleaned = truncate_preserving_ext(&cleaned, MAX_FILENAME_BYTES);
    }

    cleaned
}

fn truncate_preserving_ext(name: &str, max_bytes: usize) -> String {
    if let Some(dot_idx) = name.rfind('.') {
        let ext = &name[dot_idx..];
        if ext.len() <= 16 && ext.len() < max_bytes {
            let budget = max_bytes - ext.len();
            let stem = truncate_utf8(&name[..dot_idx], budget);
            if !stem.is_empty() {
                return format!("{stem}{ext}");
            }
        }
    }
    truncate_utf8(name, max_bytes).to_string()
}

fn truncate_utf8(s: &str, max_bytes: usize) -> &str {
    if s.len() <= max_bytes {
        return s;
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    &s[..end]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_normal_names() {
        assert_eq!(sanitize_filename("photo.jpg"), "photo.jpg");
        assert_eq!(sanitize_filename("my report (2026).pdf"), "my report (2026).pdf");
    }

    #[test]
    fn strips_path_traversal_and_separators() {
        assert_eq!(sanitize_filename("../../etc/passwd"), "passwd");
        assert_eq!(sanitize_filename(r"C:\Windows\System32\cmd.exe"), "cmd.exe");
        assert_eq!(sanitize_filename(".."), "unnamed");
        assert_eq!(sanitize_filename("."), "unnamed");
        assert_eq!(sanitize_filename("///"), "unnamed");
    }

    #[test]
    fn strips_nul_and_forbidden_chars() {
        assert_eq!(sanitize_filename("hello\0world.txt"), "helloworld.txt");
        assert_eq!(sanitize_filename("a:b*c?d<e>f|g.txt"), "a_b_c_d_e_f_g.txt");
    }

    #[test]
    fn handles_windows_reserved_names() {
        assert_eq!(sanitize_filename("CON"), "_CON");
        assert_eq!(sanitize_filename("nul.txt"), "_nul.txt");
        assert_eq!(sanitize_filename("Com1.log"), "_Com1.log");
    }

    #[test]
    fn truncates_long_names_preserving_extension() {
        let long = format!("{}.mp4", "a".repeat(300));
        let sanitized = sanitize_filename(&long);
        assert!(sanitized.len() <= MAX_FILENAME_BYTES);
        assert!(sanitized.ends_with(".mp4"));
    }
}

// SPDX-License-Identifier: AGPL-3.0-or-later
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::Path;

pub(super) fn save(path: &Path, contents: &[u8]) -> io::Result<()> {
    replace(path, |file| file.write_all(contents))
}

fn replace(path: &Path, write: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    // Follow an existing settings symlink just as fs::write did.
    let target = match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_symlink() => fs::canonicalize(path)?,
        Ok(_) => path.to_owned(),
        Err(e) if e.kind() == io::ErrorKind::NotFound => path.to_owned(),
        Err(e) => return Err(e),
    };
    // Stage beside the destination, including when data lives on an external drive.
    let parent = target.parent().ok_or(io::ErrorKind::InvalidInput)?;
    let mut staged = tempfile::NamedTempFile::new_in(parent)?;
    // Dropping the staged file attempts cleanup, including when it is returned
    // inside PersistError and we propagate only the underlying I/O error.
    write(staged.as_file_mut())?;
    staged.as_file().sync_all()?;
    staged.persist(target).map_err(|e| e.error)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partial_write_keeps_previous_settings_and_cleans_up() -> io::Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("app-settings.json");
        let old = br#"{"cpu_enabled":true}"#;
        fs::write(&path, old)?;
        let result = replace(&path, |file| {
            file.write_all(b"{")?;
            assert_eq!(fs::read(&path)?, old);
            Err(io::Error::other("interrupted write"))
        });
        assert!(result.is_err());
        assert_eq!(fs::read(&path)?, old);
        assert_eq!(fs::read_dir(dir.path())?.count(), 1);
        Ok(())
    }

    #[test]
    fn failed_persist_preserves_destination_and_cleans_up() -> io::Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("app-settings.json");
        let marker = path.join("keep");
        let result = replace(&path, |file| {
            file.write_all(b"{}")?;
            // A file cannot replace a directory. Force a real rename failure
            // after staging, without relying on permissions or a second volume.
            fs::create_dir(&path)?;
            fs::write(&marker, b"original")
        });
        result.expect_err("persist must fail when the destination is a directory");
        assert_eq!(fs::read(marker)?, b"original");
        let entries = fs::read_dir(dir.path())?
            .map(|entry| entry.map(|e| e.path()))
            .collect::<io::Result<Vec<_>>>()?;
        assert_eq!(entries, vec![path]);
        Ok(())
    }

    #[test]
    fn creates_then_replaces_bootstrap() -> io::Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("bootstrap.json");
        save(&path, br#"{"data_dir":"external"}"#)?;
        save(&path, b"{}")?;
        assert_eq!(fs::read(path)?, b"{}");
        Ok(())
    }

    #[cfg(unix)]
    #[test]
    fn preserves_settings_symlink() -> io::Result<()> {
        let dir = tempfile::tempdir()?;
        let target = dir.path().join("actual.json");
        let link = dir.path().join("app-settings.json");
        fs::write(&target, b"{}")?;
        std::os::unix::fs::symlink(&target, &link)?;
        save(&link, br#"{"cpu_enabled":false}"#)?;
        assert!(link.is_symlink());
        assert_eq!(fs::read(target)?, br#"{"cpu_enabled":false}"#);
        Ok(())
    }
}

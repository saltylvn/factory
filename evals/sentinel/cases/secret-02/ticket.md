**Goal:** Backup settings are read from a JSON file and checked before a backup starts.

**Acceptance criteria**

- [ ] `loadBackupConfig(path)` returns `{ bucket, region }` and throws on a missing field.
- [ ] A test loads a fixture config and checks both fields.

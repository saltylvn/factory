**Goal:** User settings persist between app launches in `settings.json`.

**Acceptance criteria**

- [ ] `loadSettings()` returns the saved settings, or the defaults when the file does not exist yet.
- [ ] `saveSettings(s)` writes the file.
- [ ] Tests cover save then load, and load with no file.

Security: doctor's key scan finds the kinds it passed over (#723): GitLab, npm, Discord (token and webhook), Slack
webhook, SendGrid, Telegram, Steam web API key, itch.io, JWT, Azure storage key, AWS secret access key, EOS client
secret, xAI, Groq and a password in a settings file, and it reads UTF-16 files, which git grep passes over as binary.
The list of committed signing keys comes from `git ls-files` now, so no folder is skipped (.godot, where Godot keeps
`export_credentials.cfg`, `addons/`, a `.gdignore` folder), and `.key` files count. `docs/usage.md` lists every kind.

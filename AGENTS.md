# Emerge & Sugir Agent Hub — Root Instructions

This repository organizes AI agent rules, skills, and scripts by domain:

- `deployment/` — Multi-environment deployments for **Emerge (`em`)** and **Sugir (`sg`)**. Always read `deployment/AGENTS.md` and `deployment/rules.md` before running any deploy.
- `discord/` — Discord / notification integrations (planned).
- Future domains (`qc/`, `test/`, etc.) follow the same modular subfolder pattern: `<domain>/AGENTS.md`, `<domain>/rules.md` (if needed), and `<domain>/.agents/skills/<skill>/`.

## Global Safety Rules

1. **Never commit or print secrets** (`.env`, `*deploypwd*.txt`, tokens, API keys, passwords).
2. **Always check domain-specific `rules.md`** before executing state-changing or production operations.
3. **Keep each domain self-contained** with clear docs (`README.md`, `AGENTS.md`) and `.env.example` templates.

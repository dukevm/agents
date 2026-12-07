# Emerge & Sugir Engineering Agent Hub

A modular workspace of AI agent rules, skills, and automation scripts for **Emerge** (TFS) and **Sugir** (Git) engineering workflows — starting with multi-environment deployment (`dev`/`staging`/`prod`) and expanding to Discord/ops integrations, QC checks, and automated testing.

## Structure

```text
agents/
├── AGENTS.md           # Top-level agent hub instructions & conventions
├── README.md           # Overview (this file)
├── .gitignore          # Blocks .env, credentials, logs, and build artifacts
├── deployment/         # Multi-env deployment skills, rules & scripts (/deploy)
│   ├── AGENTS.md
│   ├── rules.md
│   ├── .env.example
│   ├── emerge/         # Emerge (em) — TFS branches & script map
│   ├── sugir/          # Sugir (sg) — Git components & script map
│   └── .agents/skills/deploy/
└── discord/            # Discord bot / notification workflows (upcoming)
```

## Quick Start

1. Copy `deployment/.env.example` to `deployment/.env` and fill in your local values (`.env` is gitignored).
2. Run a dry-run deployment check:
   ```powershell
   & "C:\Users\minhduc\Desktop\emerge\agents\deployment\.agents\skills\deploy\scripts\deploy.ps1" -Project em -Env staging -Component be -DryRun
   ```
3. Or invoke via agent: `/deploy em|sg dev|staging|prod [component]`.

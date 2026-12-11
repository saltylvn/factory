# Security

The Factory runs AI agents that can write code and open pull requests, so reports about its boundaries are welcome.

## Reporting a problem
- Do not open a public issue for a security problem.
- Use GitHub's private vulnerability reporting on this repository (Security tab, "Report a vulnerability").
- Say what you did, what you expected and what happened. A small reproduction helps most.

## What is in scope
- The guard hook (`scripts/agent-guard.sh`), the merge gate, the token scripts and the attest job.
- Anything that lets one agent role act as another, merge without a review, or read a token it was not issued.

## Known limits
The threat model (`playbook/threat-model.md`) lists the threats, the control for each, and the limits that are still open.

## Secrets
No key, token or `.env` file belongs in this repository. If you find one, report it the same way.

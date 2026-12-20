# AI attribution policy

Every pull-request commit must contain exactly one `AI-Assisted-By` trailer in the final commit-message trailer block.

Accepted values:
- `AI-Assisted-By: GitHub Copilot`
- `AI-Assisted-By: Claude Code`
- `AI-Assisted-By: None`

Use `None` only when no AI agent contributed to the commit. This is a self-declaration, not cryptographic proof of AI authorship. GitHub PR approvals, not `Human-Reviewed-By` trailers, establish review approval.

Existing commits must be amended or rebased to comply; rewriting published commits changes their SHAs. Human reviewers must approve the final revision. The CI check must be configured as a required status check in repository rules to block merges.

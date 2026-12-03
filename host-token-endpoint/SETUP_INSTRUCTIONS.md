# Human Actions Required Before Production Use

This endpoint is a framework — it returns a token once configured correctly.

## Installation Types

The endpoint supports two GitHub App installation types:

| Type | Where to install | Best for |
|------|-----------------|----------|
| **Account-level** | User/org Settings → GitHub Apps → Install | Multiple repos, same owner |
| **Repo-level** | Repo Settings → Integrations → GitHub Apps → Install | Single repo, granular control |

**To install at repo level:** You need admin access to the repo. Go to the repo's Settings → Integrations → GitHub Apps, or visit the App's public page (github.com/apps/your-app-name) and click "Install" → select the repo.

**Note:** Both installation types are supported. The endpoint attempts auto-detection by querying `/app/installations` and matching the requested repo against each installation's `repository` field. If a match is found, it uses that installation (repo-level); otherwise it falls back to the first installation in the list (assumed account-level). The same token API (`/app/installations/{id}/access_tokens`) works for both types. **Warning:** Only account-level installations have been tested; repo-level may need additional validation.

## Step 1: Configure Allowed Repos

Set environment variable:
```bash
export ALLOWED_GH_REPOS="my-repo-name,my-other-repo-name"
```
This restricts tokens to only those repos. Use short repo names (without owner prefix), e.g., `devcont-sb,test-agent`. The endpoint matches against both full names (`owner/repo`) and short names.

## Step 2: Provide GH App Private Key

Place the GH App private key PEM file securely on the host:
```bash
sudo mkdir -p /etc/.gh-app
sudo cp /path/to/gh-app-private-key.pem /etc/.gh-app/private-key.pem
sudo chmod 400 /etc/.gh-app/private-key.pem
```
Set environment variable (note the `_CC` suffix):
```bash
export GH_APP_PEM_PATH_CC="/etc/.gh-app/private-key.pem"
```
The endpoint reads this file but never writes to it. The PEM file is **never mounted into the container**.

## Step 3: Set App ID / Client ID

```bash
export GH_APP_ID_CC="123456"  # Your GitHub App ID (numeric) or Client ID (alphanumeric)
```
The endpoint uses this as the JWT `iss` claim. Note the `_CC` suffix on the variable name.

## Step 4: Verify Rate Limit and Audit Logs

Start endpoint (uses vars already exported in steps 1–3):
```bash
python3 host-token-endpoint/token_endpoint.py
```

Or run once without exporting to shell:
```bash
GH_APP_ID_CC="..." GH_APP_PEM_PATH_CC="..." ALLOWED_GH_REPOS="..." python3 host-token-endpoint/token_endpoint.py
```

Check audit log (written next to the script):
```bash
tail -f host-token-endpoint/gh_token_audit.log
```
Test from container:
```bash
bash .devcontainer/fetch-gh-token.sh 9876
```

## Configuration Summary

| Environment Variable | Required | Description |
|---------------------|----------|-------------|
| `GH_APP_PEM_PATH_CC` | Yes | Path to GitHub App private key PEM file on host |
| `GH_APP_ID_CC` | Yes | GitHub App numeric ID or Client ID (alphanumeric) |
| `ALLOWED_GH_REPOS` | Yes | Comma-separated list of allowed repo short names |
| `TOKEN_ENDPOINT_PORT` | No | Port for token endpoint (default: 9876) |

## Security Notes

- The PEM file (`chmod 400`) is never mounted into the container; the endpoint reads it from the host filesystem only.
- The endpoint only issues tokens for repos in `ALLOWED_GH_REPOS` (matches both `owner/repo` and short `repo` names).
- Rate limit: 300 seconds (5 min) per container/repo pair — prevents rapid token requests.
- Attempts auto-detection of installation type (repo-level match first, then falls back to first installation); same token API works for both. Only account-level tested; repo-level may need validation.
- Tokens are GitHub App **installation tokens** (`ghs_...`), valid ~1 hour, repo-scoped.
- Installation tokens cannot call `/user` (requires user-to-server OAuth); the endpoint validates against `/installation/repositories`.
- Audit log (`gh_token_audit.log`) is gitignored and remains a local host-side artifact.

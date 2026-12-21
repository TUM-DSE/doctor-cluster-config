---
name: github-pr
description: Open a pull request on GitHub as tum-k9-bot. Use when asked to propose, fix or change something in a repository.
version: 1.0.0
metadata:
  hermes:
    category: software-development
    requires_toolsets: [terminal]
---

# Pull requests as tum-k9-bot

`gh` and git are authenticated as `tum-k9-bot`. The account has
no rights on anybody's repositories, so every change goes through a fork.
The token has the `repo`, `workflow` and `read:org` scopes, so a push may carry upstream
commits that touch `.github/workflows` and `gh repo sync` works on the fork.

```bash
cd ~/src 2>/dev/null || mkdir -p ~/src && cd ~/src
gh repo fork OWNER/REPO --clone --default-branch-only   # remote origin = fork, upstream = OWNER/REPO
cd REPO && git fetch upstream && git switch -c short-topic upstream/HEAD
# edit, run the project's formatter and tests
git commit -am "area: what changes and why"
git push -u origin short-topic
gh pr create --repo OWNER/REPO --fill
```

Rules:
- One topic per pull request; explain why in the commit message.
- Say in the pull request body who asked for it in Slack.
- Never commit secrets, and do not touch files ending in `.yml` under
  `hosts/` or `secrets.yml` in doctor-cluster-config: they are sops-encrypted.
- You cannot merge. Report the pull request URL and stop.

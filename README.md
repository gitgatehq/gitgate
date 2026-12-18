<p align="center">
  <img src="docs/gitgate.png" width="104" height="104" alt="">
</p>
<h1 align="center">GitGate</h1>
<p align="center">Git credentials and commit identities for macOS</p>
<p align="center">
  <strong><a href="https://github.com/quandelia/gitgate/releases/download/v0.1.5/GitGate-0.1.5-arm64.dmg">Download for macOS</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/quandelia/gitgate/releases/tag/v0.1.5">Release notes</a>
  &nbsp; · &nbsp; <a href="docs/development.md">Build from source</a>
</p>
<p align="center"><sub>v0.1.5 &nbsp; · &nbsp; Apple silicon &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Git 2.36+</sub></p>

![GitGate showing repository access, token expiry dates and Touch ID](docs/access.png)

Keep using `git clone`, `git pull` and `git push`. When Git needs a token for a private HTTPS repository, GitGate can save it in Keychain and reuse it for the repositories you choose. Set a separate commit name and email for work, personal projects or each organization.

## Install

1. Open the [signed and notarized disk image](https://github.com/quandelia/gitgate/releases/download/v0.1.5/GitGate-0.1.5-arm64.dmg) and drag **GitGate** to **Applications**.
2. Open GitGate from Applications and eject the disk image. If you open GitGate directly from the image, choose **Move to Applications**.
3. Select **Enable GitGate**. GitGate takes over HTTPS authentication for all servers until you disconnect. SSH authentication stays unchanged.
4. Clone or pull a private repository over HTTPS. Check the server and repository in the prompt, then enter a token or [import one from Keychain](docs/import.png).

You can quit GitGate after setup. Git starts the helper when it needs credentials.

## Updates

Choose **GitGate → Check for Updates…** or enable automatic checks in **Settings**. You decide when to install. Only the desktop app checks for updates. Git commands never trigger a check.

Upgrading from v0.1.3 or earlier? Quit GitGate and replace the app in its current folder once using the DMG. This keeps the path Git uses for authentication.

## Choose where a token works

**This repository only** is the default. You can also share a token with current and future repositories directly under one group. For example, `git.example.org/team` covers `team/web` and `team/api`. It excludes `team/mobile/ios` and other servers or ports. A repository-specific token takes precedence. The server still decides which operations the token permits.

**Access** shows saved accounts, recent requests and known expiry dates. Expand a row to see repositories, replace a token or remove it. GitGate can remind you before a known expiry.

**Manual** works with HTTPS Git servers that accept a username and token. Optional GitHub, GitLab and Forgejo / Gitea lookups can fill in the username. Expiry stays **Unknown** if the server doesn't provide it.

<details>
<summary>Switching from Git Credential Manager</summary>

On the next matching HTTPS request, GitGate can offer to copy a personal access token from the default macOS Keychain store. The original stays in place. Imported tokens show **Unknown** expiry because importing skips the provider lookup. GitGate cannot renew browser sign-ins. For those accounts, choose **Use another token**.

<p align="center"><img src="docs/import.png" width="480" alt="Review the account, repository scope and Touch ID setting before importing a token"></p>
</details>

## Set your commit identity

In **Identities**, edit your default Git name and email or assign a profile to a group on one or more servers. Profiles match HTTPS and SSH remotes. A local repository override can take priority over a group profile. Existing commits stay unchanged.

![A work identity applied to repositories on two Git servers](docs/identities.png)

## Touch ID and local access

Local programs can request tokens through Git. **Require Touch ID** protects token retrieval. It cannot verify the intended Git operation or prevent reuse once Git receives the token. On a compatible Mac with an enrolled fingerprint, use **Settings → Test Touch ID** before enabling it for new tokens.

## Disconnect or uninstall

Choose **Settings → Disconnect** before moving or deleting GitGate. This removes its global Git include. Saved tokens and explicit author edits remain. To delete a saved token, remove it in **Access**. Revoke it separately on the Git server.

## Help and security

See [development and troubleshooting](docs/development.md) for builds, tests, signing and manual removal. [Report a bug](https://github.com/quandelia/gitgate/issues) or [report a security issue privately](SECURITY.md).

## License

GitGate is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`).

Copyright © 2026 Quandelia

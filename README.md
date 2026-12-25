<p align="center">
  <img src="docs/gitgate.png" width="104" height="104" alt="">
</p>
<h1 align="center">GitGate</h1>
<p align="center">Git credentials, identities and push approvals for macOS</p>
<p align="center">
  <strong><a href="https://github.com/gitgatehq/gitgate/releases/download/v0.1.7/GitGate-0.1.7-arm64.dmg">Download GitGate 0.1.7 for macOS</a></strong>
  · <a href="https://github.com/gitgatehq/gitgate/releases/tag/v0.1.7">Release notes</a>
  · <a href="docs/development.md">Build from source</a>
</p>
<p align="center"><sub>Apple silicon &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Git 2.54+</sub></p>

GitGate is free and open source. All features work without a GitGate account.

## Install

1. Download the [signed and notarized disk image](https://github.com/gitgatehq/gitgate/releases/download/v0.1.7/GitGate-0.1.7-arm64.dmg) and open it.
2. Drag **GitGate** to **Applications**. If you open GitGate directly from the disk image, choose **Déplacer dans Applications**.
3. Launch GitGate from Applications and eject the disk image. Keep the app in place so Git can find it.

**Upgrading from 0.1.5 or earlier?** Disconnect Git in the old app before replacing it. This release uses a new workspace and Keychain vault. Add your projects again and configure dedicated tokens before your first HTTPS operation. Previous tokens are not migrated or revoked.

## Set up GitGate

In **Réglages → Général**, enable HTTPS. Git needs `~/.local/bin` on its PATH to find `git-remote-gitgate`. Connect a browser account or add a personal token in **Comptes**.

Use ordinary HTTPS remotes such as `https://github.com/team/project.git` without embedded credentials. GitGate installs URL rewrites for registered OAuth servers and configured repository or group prefixes. Check `git remote get-url --push origin` in the checkout. A managed URL starts with `gitgate://`. The stored remote stays unchanged. You can quit the app and continue using `git clone`, `git fetch`, `git pull` and `git push`.

Choose **Projets → + Projet**. GitGate scans the selected folder locally. Select repositories from a larger folder or give a single project a name, icon and color. The project shows its Git destination, commit identity, HTTPS token or SSH status, and push protection. A folder without Git offers **Initialiser Git**. A local repository offers **Ajouter un dépôt distant**.

The sidebar groups projects by organization by default. Click the stack icon beside search to switch between grouped and flat views. Click an organization to expand or collapse it. GitGate remembers the layout and collapsed groups. Searching temporarily expands matching groups.

**Modifier** changes the project’s appearance. The **…** menu opens Finder, opens the remote website or removes the project from the list. Removing a project keeps its files, Git settings, tokens and push rules. Add the folder again to restore its listing.

**Réglages → Général** controls HTTPS authentication and push approval independently. Enabling HTTPS routes matching URLs through the GitGate transport. SSH users can enable push approval alone. If Git points to another installation, reconnect explicitly from the intended copy. Set a default author in **Identité Git globale**. The project’s **Identité de commit** row sets a local override or restores inheritance.

## Accounts

GitHub.com and GitLab.com are built in. Open **Comptes → + Compte**, enter a destination such as `github.com/team`, select the repositories and choose **Continuer avec…**. GitHub requires the GitGate for macOS app to be installed on the selected repositories. Install the [GitGate for macOS integration](https://github.com/apps/gitgate-for-macos) on your GitHub account or organization.

For a self-hosted GitLab or Forgejo instance, see [private server setup](docs/development.md#browser-login). Never enter an application secret.

For registered hosts, you can also start with a normal Git HTTPS command. GitGate tries anonymous reads first when no account matches. Private reads and pushes can open the account window in an interactive session. GitHub displays a device code to enter on github.com/login/device. GitLab and Forgejo return to the app from the browser. Confirm only requests you initiated. GitGate verifies your username and resumes the command. It renews expiring access tokens in the private Keychain when a refresh token is available.

By default, the first Git prompt applies to that repository. Check the group option to include future repositories directly in the group. For example, `git.example.org/team` includes `team/web` and `team/api`, excluding `team/mobile/ios` and other servers or ports. An explicit repository assignment wins. Change it in **Projets → Compte HTTPS**. This choice controls where GitGate uses an account. The server independently determines the token's permissions. **Forgejo OAuth can grant all of your account rights.** Consider a restricted personal token or SSH instead.

Personal tokens and Keychain import remain available. **Options du serveur** allows manual usernames or a private server API. Imported originals stay in Keychain. In **Comptes**, use **Modifier** to rename an account or edit its coverage and **…** to reconnect or remove it. Removal deletes the local entry. Revoke authorization separately on the server.

## Touch ID and push approval

GitGate stores credentials in the macOS data protection Keychain. Its signed transport authenticates Smart HTTP requests without passing tokens to Git or answering credential queries. Reads and allowed pushes need no biometric prompt. A protected push requests Touch ID once for the full set of updates to that remote. Every new push requires a fresh decision. GitGate compares the current rules with a separate Keychain record and rejects writes on mismatch. Changing protected rules requires Touch ID.

Open a project and choose **Protection des pushs → Modifier**. Set a default for branches and tags. **Ajouter une branche** searches local and remote-tracking branches and accepts an exact branch name. For example, allow ordinary pushes, confirm pushes to `development` and require Touch ID for `production`. Activate protection when prompted. The strongest requirement covers all updates in one push.

GitGate checks managed HTTPS writes immediately before sending them, even if a client skips hooks. SSH and other unmanaged URLs use a local pre-push hook that clients can skip. Imported originals, previously issued credentials and independent SSH keys can still grant direct access. Enforce branch protection on your server and restrict all agent credentials there.

The transport supports Smart HTTP, branch and tag updates, and buffers each pack request in memory (256 MiB maximum). It rejects redirects, signed push certificates and unsupported ref namespaces. Use the canonical server and repository URL. Git LFS and clients that implement their own transport need separate configuration.

## Updates and removal

Distribution builds offer updates in **Réglages → À propos**. Choose **Réglages → Général → Tout déconnecter** before moving or deleting GitGate. This removes its global Git include and pauses approvals. Saved tokens, rules and explicit author edits remain.

## Help and security

See [development and troubleshooting](docs/development.md) for builds, tests, signing and manual removal. [Report a bug](https://github.com/gitgatehq/gitgate/issues) or [report a security issue privately](SECURITY.md).

## License

GitGate is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`).

Copyright © 2026 Quandelia

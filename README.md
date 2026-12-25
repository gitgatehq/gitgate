<p align="center">
  <img src="docs/gitgate.png" width="104" height="104" alt="">
</p>
<h1 align="center">GitGate</h1>
<p align="center">Git credentials, identities and push approvals for macOS</p>
<p align="center">
  <a href="docs/development.md">Build from source</a> · <a href="docs/release-notes.md">Release notes</a>
</p>
<p align="center"><sub>Apple silicon &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Git 2.54+</sub></p>

GitGate is free and open source. All features work without a GitGate account.

## Install

Build a [provisioned app](docs/development.md#signing-and-touch-id) and move GitGate.app to Applications before opening it. Keep it there so Git can find the executable.

In **Réglages → Général**, enable HTTPS. Git needs `~/.local/bin` on its PATH to find `git-remote-gitgate`. Add a dedicated access token in **Jetons** and choose which repositories it covers.

Use ordinary HTTPS remotes such as `https://github.com/team/project.git` without embedded credentials. GitGate installs URL rewrites for configured groups and repositories. Check `git remote get-url --push origin` in the checkout. A managed URL starts with `gitgate://`. The stored remote stays unchanged. You can quit the app and continue using `git clone`, `git fetch`, `git pull` and `git push`.

Choose **Projets → + Projet**. GitGate scans the selected folder locally. Select repositories from a larger folder or give a single project a name, icon and color. The project shows its Git destination, commit identity, HTTPS token or SSH status, and push protection. A folder without Git offers **Initialiser Git**. A local repository offers **Ajouter un dépôt distant**.

The sidebar groups projects by organization by default. Click the stack icon beside search to switch between grouped and flat views. Click an organization to expand or collapse it. GitGate remembers the layout and collapsed groups. Searching temporarily expands matching groups.

**Modifier** changes the project’s appearance. The **…** menu opens Finder, opens the remote website or removes the project from the list. Removing a project keeps its files, Git settings, tokens and push rules. Add the folder again to restore its listing.

**Réglages → Général** controls HTTPS authentication and push approval independently. Enabling HTTPS routes matching URLs through the GitGate transport. SSH users can enable push approval alone. If Git points to another installation, reconnect explicitly from the intended copy. Set a default author in **Identité Git globale**. The project’s **Identité de commit** row sets a local override or restores inheritance.

## Choose where a token works

Use **Jetons → + Jeton** to enter a server and group, select a known destination or import from Keychain. Account verification runs on validation or save for recognized providers. Use **Options du serveur** to enter a username directly or select the API for a private server. GitGate copies selected access tokens and keeps the original Keychain entries. Expiry is unknown when unavailable.

Select **Jeton HTTPS** in a project to associate a compatible token or create one. Sharing with a group covers current and future repositories directly under that group. For example, `git.example.org/team` covers `team/web` and `team/api`. It excludes `team/mobile/ios` and other servers or ports. A repository-specific token takes precedence. Selecting the group default restores inheritance. The server decides which operations a token permits.

Choose **Jetons** to see the account, expiration and covered repositories. **Modifier** edits the name or coverage in its section. The **…** menu replaces or deletes the token. Deleting a token removes the local GitGate entry. Revoke the token separately on the server.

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

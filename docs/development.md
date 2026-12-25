# Developing GitGate

Git invokes the same executable with `--remote` for managed HTTPS requests and `--pre-push` for other destinations. The helper exits before the desktop app starts [Sparkle](https://sparkle-project.org/), the only external dependency. Local builds omit the update feed.

| Directory | Responsibility |
| --- | --- |
| [App](../Sources/GitGate/App) | Entry point, shared state, models and reminders |
| [Git](../Sources/GitGate/Git) | Smart HTTP transport, push policy, Git configuration and repository inspection |
| [Security](../Sources/GitGate/Security) | Keychain, import and optional account lookups |
| [UI](../Sources/GitGate/UI) | SwiftUI views and the Git authentication window |
| [Tests](../Tests/GitGateTests) | Git integration, access rules, Keychain fixtures and local author edits |
| [Resources](../Resources) and [scripts](../scripts) | App metadata, icon generation, packaging and signing |

## Build and test

Run these commands from the repository root on macOS with Swift 6, Git 2.54 or later and the macOS SDK.

```sh
make build
swift test
open dist/GitGate.app
```

For the complete local suite, run the following in a logged-in macOS session. Git tests use temporary homes. Keychain tests create disposable entries.

~~~sh
GITGATE_KEYCHAIN_TEST=1 swift test --no-parallel
~~~

## Signing and Touch ID

`make build` replaces `dist/GitGate.app` with a fresh bundle. Set `GITGATE_OUTPUT_DIR` to change the output directory. The default signature is ad hoc. For a provisioned build, export `GITGATE_SIGNING_IDENTITY`, `GITGATE_PROFILE` and `GITGATE_ENTITLEMENTS`. The bundle ID comes from the application identifier in your entitlements.

The HTTPS transport requires a signed build with an Apple provisioning profile. **Settings → Security → Test Touch ID** tests the biometric policy. The test suite uses disposable Keychain entries and isolated Git homes. The local pack exchange test replaces network I/O with bare Git processes and injects the approval callback.

Git finds `git-remote-gitgate` in `~/.local/bin`. The signed process asks Git to prepare a pack using stateless RPC, checks the final destination refs and object IDs, and sends the reviewed request itself. The Git subprocess never receives the authentication header.

## Browser login

GitHub.com and GitLab.com have built-in registrations. For self-hosted GitLab or Forgejo, register a public desktop client once per HTTPS host. Configure **Réglages → Général → Connexion par navigateur** with the hostname (including a nonstandard port), provider and public Client ID. The client must be hosted at the server root. The Git HTTPS integration must be active. Reconnect from the installed app if GitGate reports a stale configuration.

| Service | Registration |
| --- | --- |
| [GitHub.com](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app) | Create a GitHub App, enable Device Flow and expiring user tokens, request Contents read/write and install it for the repositories to be used. An organization may require admin approval. Use the Client ID, not the numeric App ID. |
| [GitLab](https://docs.gitlab.com/api/oauth2/) | Create a non-confidential application with `read_user` and `write_repository`. |
| [Forgejo](https://forgejo.org/docs/latest/user/authentication/oauth2-provider/) | Create a public OAuth2 application in the instance's user settings. OAuth may grant full account access. |

For GitLab and Forgejo register the exact redirect URI `eu.quandelia.gitgate://oauth/callback`. The app uses PKCE S256. Instances must accept this custom scheme, public clients and trusted HTTPS certificates. For incompatible servers, use a personal access token or SSH.

For an independent distribution, replace the public identifiers in [OAuthClient.bundled](../Sources/GitGate/Security/OAuth.swift) with those of your own registrations. Only public IDs belong in the app. No client secret, app private key or user token is required to build. Registering a host routes all matching HTTPS repository URLs through the GitGate transport. Removing a registration leaves existing accounts and their explicit coverage intact.

## Releases

Install [uv](https://docs.astral.sh/uv/) and set up a Developer ID Application signing identity and a `notarytool` profile in Keychain. Use a matching provisioning profile and entitlements for your Apple team and app.

Export these variables or put the assignments in `.env.release` at the repository root. Only `make release` loads this local Bash file. Keep private keys and passwords in Keychain.

```sh
GITGATE_SIGNING_IDENTITY="Developer ID Application: Example (ABCD123456)"
GITGATE_PROFILE="$HOME/signing/app.provisionprofile"
GITGATE_ENTITLEMENTS="$HOME/signing/app.entitlements"
GITGATE_NOTARY_PROFILE="my-notary-profile"
```

For a separate distribution, run `swift package resolve` and then `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account GitGate` once. Keep the private key in Keychain. In [Info.plist](../Resources/Info.plist), set `SUPublicEDKey` to the public key and `SUFeedURL` to your own GitHub repository’s `releases/latest/download/appcast.xml` URL.

1. Increment both version fields in Info.plist, update the [in-app release notes](release-notes.md) and README links, then run the tests.
2. On Apple silicon, run `make release`. It signs the app, builds the [installer layout](../scripts/installer) with `uvx dmgbuild`, signs and notarizes the DMG, staples the ticket and checks Gatekeeper. It then signs and verifies the Sparkle feed and DMG.
3. Attach the versioned DMG, its `.sha256` file and `appcast.xml` from `dist/` to the matching GitHub release. Publish all three together as **Latest**. Editing the signed feed breaks verification.

To test an upgrade, open a separate copy of an earlier Sparkle-enabled release, select **Check for Updates…**, install and verify the new version after relaunch.

The dark interface uses [the white logo](../Resources/logo-white.png). The menu bar template and launcher use the [native mark](../Sources/GitGate/UI/GateMark.swift). After changing the launcher, run `make build` and copy `.build/GitGate.iconset/icon_256x256.png` to `docs/gitgate.png` for the README.

## Troubleshooting

- **Git never prompts.** Check that the remote uses HTTPS, that the app is still at its original path and that the client uses the system Git configuration. Check that `command -v git-remote-gitgate` resolves the launcher and that the push URL uses `gitgate://`. Noninteractive jobs cannot open the token editor.
- **Wrong author.** In the checkout, run `git config --show-origin --get user.email`. A local override can take priority over the global default.
- **Push approval missing.** Compare `git --version` with **Settings → General**. Use Git 2.54 or later in the client doing the push. With Push approval enabled in Settings → General and at least one saved rule, `git hook list pre-push` should include `gitgate`. The first rule registers the hook in GitGate’s managed include. Deleting the last rule removes it.
- **App already removed.** Remove only GitGate’s include with the command below. Local metadata and generated rules remain in `~/Library/Application Support/GitGate/`.

```sh
git config --global --fixed-value --unset-all include.path "$HOME/Library/Application Support/GitGate/gitconfig"
```

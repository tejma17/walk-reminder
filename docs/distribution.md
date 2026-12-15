# Distribution

This project can be shared three ways:

1. source build from GitHub
2. GitHub Release zip
3. Homebrew Cask from a tap

## Put The Code On GitHub

Extract the source archive and create a local Git repository. Set your preferred public commit identity before committing.

```sh
cd walk-reminder
git init
git config user.email "YOUR_PUBLIC_OR_NOREPLY_EMAIL"
git add .
git commit -m "Initial Walk Reminder app"
```

Create and push a GitHub repo with GitHub CLI:

```sh
gh auth status
gh repo create OWNER/walk-reminder --private --source=. --remote=origin --push
```

Use `--public` instead of `--private` if you want anyone to install from release
assets without GitHub authentication.

## Share As Source

This is the simplest private-company option:

```sh
git clone https://github.com/OWNER/walk-reminder.git
cd walk-reminder
./scripts/install.sh
```

This builds the app, installs it to:

```text
~/Applications/Walk Reminder.app
```

and creates the correct per-user LaunchAgent:

```text
~/Library/LaunchAgents/local.walk-reminder.plist
```

## Create A GitHub Release Zip

Build a distributable app zip:

```sh
cd walk-reminder
./scripts/package.sh 1.0.0
```

Outputs:

```text
dist/Walk-Reminder-1.0.0.zip
dist/Walk-Reminder-1.0.0.zip.sha256
```

Create a GitHub Release:

```sh
gh release create v1.0.0 \
  dist/Walk-Reminder-1.0.0.zip \
  --title "Walk Reminder 1.0.0" \
  --notes "Initial release"
```

Colleagues can download the zip, move `Walk Reminder.app` to Applications, open
it, and use **Start Service**.

For broader distribution outside your own Mac, use an Apple Developer ID to sign
and notarize the app. The current local ad-hoc signature is fine for personal or
internal testing, but macOS Gatekeeper may warn colleagues when they open the app
from a downloaded zip.

## Homebrew Cask

Homebrew Cask works best when the release zip is reachable without a browser
login. Public GitHub releases are easiest. Private release assets can be awkward
for colleagues because Homebrew needs authenticated access.

1. Create a tap repo:

```sh
gh repo create OWNER/homebrew-tools --private
git clone https://github.com/OWNER/homebrew-tools.git
cd homebrew-tools
mkdir -p Casks
```

2. Copy the template:

```sh
cp ../walk-reminder/Packaging/Homebrew/Casks/walk-reminder.rb.template Casks/walk-reminder.rb
```

3. Replace:

- `OWNER`
- `version`
- `sha256`

Get the SHA-256 from:

```sh
cat ../walk-reminder/dist/Walk-Reminder-1.0.0.zip.sha256
```

4. Commit and push the tap:

```sh
git add Casks/walk-reminder.rb
git commit -m "Add Walk Reminder cask"
git push
```

5. Colleagues install:

```sh
brew tap OWNER/tools https://github.com/OWNER/homebrew-tools
brew install --cask OWNER/tools/walk-reminder
```

The cask installs the app and runs:

```text
Walk Reminder.app/Contents/MacOS/walk-reminder --install-agent
```

That command creates the LaunchAgent pointing to the installed app path.

## Updating A Release

1. Change code.
2. Bump the version in `Resources/Info.plist`.
3. Run `./scripts/package.sh NEW_VERSION`.
4. Create a GitHub Release tag `vNEW_VERSION`.
5. Update the Homebrew cask `version` and `sha256`.
6. Commit and push the tap.

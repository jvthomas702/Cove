# Contributing to Cove

Contributions are welcome, including reproducible bug reports, accessibility improvements, documentation, tests and fixes for agent integrations.

## Development setup

Cove targets macOS 14 or later. Use a Mac with Xcode or the Xcode Command Line Tools for Swift builds. Full Xcode is needed for the native UI tests.

```sh
git clone https://github.com/jvthomas702/Cove.git
cd Cove
swift build
swift test
```

For manual testing of the normal app, follow the build and install instructions in the [README](README.md). That installation can request permissions and configure integrations, so use the isolated host for UI-only work whenever possible.

```sh
./scripts/ui-test-host.sh
```

The host uses separate preferences and recorded sports fixtures. See the README's UI tests section for running the native XCUITest suite.

## Choose a contribution

- Check open issues and pull requests for existing work.
- If proposing a change to permissions, agent approval handling, local HTTP endpoints or phone relays, describe the problem and discuss the approach before investing in a large change.
- Keep unrelated changes in separate pull requests. Include regression tests for behavior changes where practical.
- Useful starting areas include setup documentation, reproducible integration bugs, keyboard and accessibility behavior, and coverage for existing features.

## Test the relevant paths

Use the Swift test commands above for application changes. Depending on the files affected, the existing CI workflow also runs:

```sh
node --test Tests/Browser/extension.test.cjs
python3 -m unittest discover -s Tests/Codex -v
```

Include your macOS version, what you tested, and any checks you could not run in the pull request. For UI changes, screenshots from the isolated test host can help reviewers.

## Privacy and security

Do not include real calendar subscription URLs, ntfy topics or credentials, agent prompts, private repository names, tokens, screenshots containing private data, or local file paths containing personal information in issues or pull requests. Use synthetic fixtures and redact logs.

Avoid posting exploit details for an unpatched vulnerability in a public issue. If GitHub private vulnerability reporting is available in the repository's Security tab, use it. Otherwise, ask for a private reporting channel without including the sensitive details.

By contributing, you agree that your contribution can be distributed under Cove's [MIT license](LICENSE).

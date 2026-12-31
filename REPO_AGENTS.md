# Development Tools — Project Profile

Read `AGENTS.md` for the installed shared rules and their linked workflow
guides. `CLAUDE.md` points to the same entry point.

## Purpose

Development Tools holds the command-line tools that Ryan's Mac app projects
share, so that each tool is written, tested and fixed once.

- **Owner:** Ryan Fahlsing.
- **Kind:** command-line tools for macOS, in one standalone Swift package. It
  ships no Mac app, so it has no Xcode project. The small apps that
  `check-launch-control` makes while it runs are test material, not products.
- **Names:** the repository and the package are `DevelopmentTools`. The products
  are the commands `check-launch` and `check-launch-control`.
- **Tools so far:** `check-launch`, which checks that a built Mac app really
  opens.
- **Users:** no project uses a tool from here yet.
- **Key document:** the [README](README.md) says what each tool does, how to run
  it, and what it can't see.

## Toolchain

| Toolchain | Checked 2026-12-29 |
| --- | --- |
| Xcode | 27.3 (27C47) |
| Swift | 6.4.4, language mode 6 |
| SDK | macOS 27.3 |
| Minimum macOS | 27.3; the newest release is 27.3.1, and a [temporary exception](#project-rules) keeps 27.3 |

- On that date Swift 6.4.4 was the newest release both in Xcode and on
  Swift.org, so the commands use Xcode's. An app builds these tools with its
  own recorded toolchain, so they have to build with that one too.
- `Package.swift` also turns on six upcoming Swift features and strict memory
  safety for every target.

## Commands

Run these from the repository's top folder. Build output stays in `.build/`.

| Purpose | Command |
| --- | --- |
| Build | `swift build` |
| Test | `swift test -Xswiftc -warnings-as-errors` |
| Check `check-launch` on a real Mac, with its control | `swift build && "$(swift build --show-bin-path)/check-launch-control"` |
| The same, with an app's identifier and window size | Add `--identifier` and `--size`, as the [README](README.md#the-control) shows |
| Launch a tool | `"$(swift build --show-bin-path)/check-launch"`, with the arguments the [README](README.md#check-launch) gives |
| Release | None yet. See [Releases](#releases). |

The control needs a logged-in desktop whose display is awake; a locked one will
do. It opens small windows behind the others for about 40 seconds, so it counts
as screen use.

## Checks

| Change | Checks |
| --- | --- |
| Only documentation | Read it as GitHub shows it. Every command, option, name, number and link must match the code. |
| Only comments in Swift files | `swift build --build-tests -Xswiftc -warnings-as-errors` |
| Any other change | The tests |
| How `check-launch` opens, watches or quits an app, what it uses of `ToolSupport` for that, the control, or its fixture | The tests, then the control |
| A release, before its tag | The tests and the control, on the exact commit to be tagged |

GitHub runs no checks. On 2026-12-29 its Mac runner with Xcode 27.3 ran macOS
27.0.1, and the tests need 27.3.

## Modules

| Module | Responsible for | Depends on |
| --- | --- | --- |
| `ToolSupport` | What any tool may need: stop with a message, run a program, quit an app and wait, end what a tool started, use a temporary folder, clean up when interrupted. It holds no rule of a single tool. | Nothing here |
| `LaunchChecking` | The launch check: its options, its rules, and how it asks macOS. The rules reach macOS only through the `Desktop` protocol, so that tests can use a pretend Mac. | `ToolSupport` |
| `check-launch` | The command: it reads the arguments, runs the check and reports. | `LaunchChecking`, `ToolSupport` |
| `check-launch-control` | Shows on a real Mac that the check accepts what it should and can fail. It runs the built command, and doesn't use `LaunchChecking`, so that it can't share a mistake with the check. | `ToolSupport` |
| `LaunchFixture` | The program inside the control's small apps. | Nothing here |
| `ToolSupportTests`, `LaunchCheckingTests` | The tests. | The modules they test |

- The modules share code with `package` access, and there is no library product,
  so another package can run the tools but not import their code.
- **Packages:** none. The tools use only what comes with macOS and Xcode.

## Tools

| Tool | Where it is | If it goes missing |
| --- | --- | --- |
| Xcode, the version recorded above | `/Applications/Xcode.app`. `xcode-select -p` prints `/Applications/Xcode.app/Contents/Developer`. | Ryan installs that version again, opens it once to finish its setup, and selects it with `sudo xcode-select -s /Applications/Xcode.app`. |
| `swift`, `git` and `xcrun`, which a test uses to build a small program | `/usr/bin`. They run the selected Xcode's tools. | They return with Xcode. |
| `open`, `codesign` and `tail`, which the control uses | `/usr/bin`, as part of macOS | If one is gone, macOS needs repair: tell Ryan. |

## Releases

- **Paths:** nothing here can publish by itself: there is no workflow, scheduled
  job or release script, so there is no switch either. A release could only be
  made by hand, by pushing a tag or on GitHub's website.
- **Approval:** no release process is approved. Every tag and release needs
  Ryan's own answer.
- **Tags:** `v<major>.<minor>.<patch>`, such as `v0.1.0`, so the pattern is
  `refs/tags/v*`. No tag is made before a tag ruleset blocks deleting and moving
  them.

## Project rules

- **Creation:** Ryan approved this repository on 2026-12-17, for when its first
  tool was ready. The approval covers five steps, in this order, and nothing
  else: a private repository with one clean first commit and the MIT license;
  the privacy check, automatic deletion of merged branches, and security alerts
  and updates while it is private; making it public only if that check passes;
  the protection of a public repository right after that; and a check of every
  setting before anything else is pushed, merged or published, or anyone is
  invited. The record is private: comment 7815089951 on
  fahlman/AgentGuidelines#60.
- **Exception to "set the minimum macOS to the newest release":** the minimum
  stays at 27.3 for now.
  - **Covers:** only this project's minimum macOS. It allows no system update
    and changes no other rule.
  - **Ends:** when Ryan updates his Mac. The minimum then follows the newest
    release again.
  - **Approved:** by Ryan on 2026-12-24, for every project. His words are
    private: his chat with Claude's cross-project manager, at
    2026-12-24T13:59:31Z, kept on his Mac.
- **Secrets:** no tool stores or prints a key, certificate or password.
- **What stays out:** team codes, the names of certificates, profiles and
  Keychain items, update feed addresses, details of private apps, and folder
  paths from anyone's Mac, apart from the one in the standard `AGENTS.md` link.
  That goes for the code, the documents, and every issue and pull request. An
  app passes a tool what it needs, from its own settings.
- **Code from other projects:** only Ryan's own code that he is willing to
  publish under this license comes in, and nothing from a GPL project. No other
  project's Git history is imported.
- **Versions:** an app uses one exact version of these tools, never a branch,
  and moves to another only in its own reviewed change. The
  [README](README.md#using-a-tool-in-an-apps-project) says how it fetches and
  builds that version, and lists each version's commit and tree. A new version's
  row is added after its tag, in a change of its own.
- **License:** MIT, in [LICENSE](LICENSE). Another license is Ryan's decision.

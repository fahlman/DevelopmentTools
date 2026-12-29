# Development Tools — Project Profile

Read `AGENTS.md` for the installed shared rules and their linked workflow
guides. `CLAUDE.md` points to the same entry point.

This is the first commit, without any code. What needs the package first is
marked **pending bootstrap**. The first pull request adds the package and
replaces those entries.

## Purpose

Development Tools holds the command-line tools that Ryan's Mac app projects
share, so that each tool is written, tested and fixed once.

- **Owner:** Ryan Fahlsing.
- **Kind:** command-line tools for macOS, in one standalone Swift package. It
  ships no Mac app, so it has no Xcode project.
- **Names:** the repository and the package are `DevelopmentTools`.
- **First tool:** `check-launch`, which checks that a built Mac app really
  opens.
- **Users:** no project uses a tool from here yet.
- **Key document:** the [README](README.md).

## Toolchain

| Toolchain | Checked 2026-12-29 |
| --- | --- |
| Xcode | 27.3 (27C47) |
| Swift | 6.4.4, language mode 6 |
| SDK | macOS 27.3 |
| Minimum macOS | 27.3; the newest release is 27.3.1, and a [temporary exception](#project-rules) keeps 27.3 |

- On that date Swift 6.4.4 was the newest release both in Xcode and on
  Swift.org, so the package uses Xcode's. An app builds these tools with its own
  recorded toolchain, so they have to build with that one too.

## Commands

Build, test and launch: pending bootstrap. There is no package to run them on.
Release: none yet, as [Releases](#releases) says.

## Checks

- **Documentation:** read it as GitHub shows it. Every name, number and link
  must be right.
- **Code:** pending bootstrap.
- **GitHub** runs no checks. On 2026-12-29 its Mac runner with Xcode 27.3 ran
  macOS 27.0.1, and the package needs 27.3.

## Modules

Pending bootstrap. The package will use only what comes with macOS and Xcode.

## Tools

| Tool | Where it is | If it goes missing |
| --- | --- | --- |
| Xcode, the version recorded above | `/Applications/Xcode.app`. `xcode-select -p` prints `/Applications/Xcode.app/Contents/Developer`. | Ryan installs that version again, opens it once to finish its setup, and selects it with `sudo xcode-select -s /Applications/Xcode.app`. |
| `swift` and `git` | `/usr/bin`. They run the selected Xcode's tools. | They return with Xcode. |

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
    private: Claude manager's chat record `03d47831-dfc6-4253-b295-0e2eafbf20b1`,
    at 2026-12-24T13:59:31Z, kept on his Mac.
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
  and moves to another only in its own reviewed change. How an app fetches and
  builds that version is settled with the first app that uses one.
- **License:** MIT, in [LICENSE](LICENSE). Another license is Ryan's decision.

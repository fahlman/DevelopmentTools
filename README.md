# Development Tools

Command-line tools that Mac app projects share, in one Swift package. There is one so far: `check-launch`.

The tools need macOS 27.3 or later, and Xcode 27.3 or later to build them. The package has no dependencies.

## check-launch

Checks that a built Mac app really opens. It launches a new copy without bringing it forward, checks its windows and quits it.

```sh
swift build
"$(swift build --show-bin-path)/check-launch" path/to/Example.app --identifier com.example.Example --window 680x460
```

Give one window rule. Sizes are in points and include the title bar.

| Rule | For | The app must |
| --- | --- | --- |
| `--window 680x460` | An app with a main window. Use the smallest size that window can have. | Open a window at least that big within 15 seconds of its launch |
| `--no-window 360x64` | A menu bar app. Use the size of its smallest real window, so that small panels don't count. | Open no window that big or bigger in the 3 seconds after it has finished launching, or in the 3 seconds after it is opened again while it runs |

The 15 seconds start when macOS answers that it has opened the app, and they cover both finishing the launch and opening the window. The 3 seconds start when the check sees that the app has finished launching, and again when macOS answers that it has opened the app again.

Either way, the app must also:

- have the given bundle identifier, both in its bundle and as a running process;
- finish launching within 15 seconds, and keep running until it is asked to quit;
- end within 10 seconds of being asked. If it doesn't, the check forces it to, and fails. It also fails when it first sees after the 10 seconds that the app has ended, because that may have been too late, and when macOS says that it didn't deliver the request, because the app may then have ended by itself. If the app survives being forced, the message gives its process number, whatever else went wrong.

The exit status is 0 when all of that held, 1 when it didn't, and 2 for a mistake in the command. The message says what the check saw.

**Good to know**

- It refuses an app in the Applications folder, whatever path leads there, and opens nothing. Only from that folder does macOS let an app turn on or replace its system extension, and replacing a VPN's extension drops its connections. Check a copy in another folder, such as the build folder.
- It needs a logged-in desktop session. Without one, macOS gives no list of windows, and the check fails instead of passing without having looked. A locked Mac is fine, because a window counts on or off screen.
- For the same reason, `--window` also passes when an app makes its window but never shows it. The message says whether the window was on screen, so look there when that matters.
- The display must be awake. While it sleeps, macOS lists windows at about 90% of their size, so a window that breaks the rule could pass for a small panel. The check then opens nothing and fails, and it also fails when the display falls asleep on the way. When nobody is at the Mac, wake the display first and keep it awake, as `caffeinate -d -u -t 300 &` does for 5 minutes, and give it a few seconds. That doesn't unlock the Mac. **Version 0.1.0 doesn't notice a sleeping display,** so there this is up to the app's script.
- Nobody should open the app's windows by hand while a `--no-window` check runs.
- It looks for windows only after the app has finished launching, and then about every 250 milliseconds. So it can miss a window that opens and closes again between two looks.
- Other copies of the app may be running, such as an installed one. The check looks only at the copy it launched. It notes which processes are running before each opening, and never quits one of those, even if macOS answers with it. When macOS gives no complete list of them, the check opens nothing and fails. It also fails when macOS answers with a copy that has no process number, and leaves that copy alone, because nothing shows that the check started it.
- The launched copy keeps its window state in a temporary folder, so the person's saved windows stay as they were. Everything else about the app is real: it uses its own settings and network as it always does. The one exception is an app that updates itself with Sparkle, which the check knows by its Sparkle framework or its `SUFeedURL`. The check passes it `-SUEnableAutomaticChecks NO`, so it neither checks for updates nor asks whether it may. When opening the app again starts a new copy instead of reaching the launched one, that copy gets the same protection, and the check fails and quits both.
- When macOS can't open the app, the check fails with its reason and shows no alert. Only Gatekeeper can still show one, for an app that was downloaded.
- Control-C, SIGTERM or a closed terminal window stops the check, which still quits the app.
- It can't see a menu bar icon, or the app's exit status.

## Using a tool in an app's project

An app uses one exact version, named by its commit, never by a tag or a branch, which can move. It moves to another version only in its own reviewed change.

| Version | Commit | Tree |
| --- | --- | --- |
| 0.1.0 | `0bccbc8ed4aa36c04034c6ccb513e2f52a9327b7` | `f69e02557f2de73f6b372648b2a01de8e81d09be` |

The tree is Git's one name for all the files of a commit, which `git rev-parse COMMIT^{tree}` prints. The same files always have the same tree, and an extra, missing or changed one gives another. A version is listed here after it is tagged, so look at this README on `main`.

The app's own script holds the commit and the tree, and does this:

1. **Fetch** that one commit into a new folder outside the project, such as one in the person's Caches folder that is named for the commit. That needs no sign-in, and only the first run needs the network.
2. **Compare** before every use, also right after fetching: name all the files in that folder again, in a new, empty repository, and require the tree. `HEAD` and `git status` can't show that nothing has changed, because they leave out files that Git is told to ignore or to take as unchanged. The tree can't show an empty folder or what is in a folder named `.git`, but Swift builds nothing from either.
3. **Build** into another folder, so that nothing the build makes counts as a change.
4. **Run** the tool from there. Its exit status is the answer.

These are the commands. `SOURCE`, `GIT` and `BUILD` stand for full paths, and `GIT` for a new folder in each step, which nothing needs afterwards.

```sh
# Fetch
mkdir -p SOURCE
git init --quiet --bare GIT
git --git-dir=GIT fetch --quiet --depth 1 https://github.com/fahlman/DevelopmentTools.git COMMIT
git --git-dir=GIT --work-tree=SOURCE checkout --quiet --detach COMMIT

# Compare: every command must succeed, and the last one must print the tree
git init --quiet --bare GIT
git -C SOURCE --git-dir=GIT --work-tree=SOURCE add --all --force .
git --git-dir=GIT write-tree

# Build: when this fails, nothing from BUILD may be run
swift build --package-path SOURCE --scratch-path BUILD

# Run: everything comes from that build
TOOLS="$(swift build --package-path SOURCE --scratch-path BUILD --show-bin-path)"
"$TOOLS/check-launch" path/to/Example.app --identifier com.example.Example --window 680x460

# Prove the check, whenever the version, the identifier or the size is new (0.1.0 can't, see below)
"$TOOLS/check-launch-control" --identifier com.example.Example --size 680x460
```

- **Run Git without anybody's settings:** with `GIT_CONFIG_NOSYSTEM=1`, and without `HOME`, `XDG_CONFIG_HOME` and every variable whose name starts with `GIT_`. A person's settings can keep a change from showing, such as one in line endings.
- **A copy that has changed isn't used, and nothing deletes it.** What is in it may be somebody's work. The script says where it is, leaves it as it is and fetches into a new folder beside it.
- **Give both paths each time.** Without them, `swift build --show-bin-path` answers for the package in the current folder, which is the app's own or none. With only `--package-path`, it names `SOURCE`'s own build folder, where this build didn't go.
- **Prove the check on the app's own values,** with the [control](#the-control) from the same build. It shows nothing about another build, or about values that it wasn't given.
- **Version 0.1.0 can't do that yet.** Its control takes no options and refuses any, with exit status 2. Run without them, it shows that the check can accept and fail on this Mac, for an identifier of the control's own, windows from 360x64 and, for a window that is too small, 2000x2000. It doesn't show that for the app's identifier or size.

## Checking a change to these tools

| Command | Shows | Needs the desktop |
| --- | --- | --- |
| `swift test -Xswiftc -warnings-as-errors` | Everything builds without warnings, the check's rules hold against a pretend app and clock, and the helpers work | No |
| `swift build && "$(swift build --show-bin-path)/check-launch-control"` | The real check accepts what it should on this Mac and, above all, can fail | Yes, with the display awake, for about 40 seconds |

### The control

The control shows that the check can fail for the values that an app's own check gets. An app's project runs it [from its own build of these tools](#using-a-tool-in-an-apps-project). In this repository, this is the control for an app whose check is `--identifier com.example.Example --window 680x460`:

```sh
swift build && "$(swift build --show-bin-path)/check-launch-control" --identifier com.example.Example --size 680x460
```

`--identifier` is the bundle identifier that the control's small apps get, and `--size` is the size from which a window counts, for either window rule. Without them, the control uses an identifier of its own and 360x64. Each can be given once, and the control refuses a size that the check would refuse.

The control makes small apps in a temporary folder:

| App | What it does |
| --- | --- |
| `WindowAlways` | Opens a window of exactly the size at its launch |
| `WindowOnReopening` | Opens such a window only when it is opened again |
| `NoWindow` | Never opens a window |
| `SmallWindows` | Opens two at its launch, one a point too narrow and one a point too short |
| `OnlyOneCopy` | Allows only a single copy of itself |

- **The check must accept or reject each for the right reason.** Four window checks run twice, first with no other app of the control's running and then while a second copy of `NoWindow` runs, as an installed app does while a new build is checked: `--no-window` with `WindowAlways`, `WindowOnReopening` and `NoWindow`, and `--window` with `WindowAlways`. The others run once, beside that second copy: both rules with `SmallWindows`, and `--window` with `NoWindow`. So does the check of `OnlyOneCopy`, where any answer will do that leaves the running copy alone. Before the second copy starts, the check must also fail without a list of windows.
- **It must refuse** another identifier, the Applications folder and window sizes that are too large to be exact, and open nothing then. For the Applications folder the control names an app that isn't there, so none can open.
- **It must leave none of the apps running,** also when it is interrupted, and leave alone a copy that it didn't start. A program that only reads the apps' files, as a backup does, must be left running too, even when the control ends that second copy.
- **Whatever stops the control,** it first ends its apps and that program and makes sure that they have ended, or says that it couldn't. A process it has seen counts as ended only when a complete list of the running processes no longer has it, and as left running only when macOS shows it, at that moment, still running the same file.
- **On screen:** the apps have no Dock icon, and their windows open behind the others. Most of the time goes to waiting: the check watches for 3 seconds after each opening, and gives up on a window only after 15. What doesn't need the Mac to itself runs at the same time.
- **With a real app's identifier,** that app can be installed and running. The control's apps leave its saved windows alone, and `OnlyOneCopy` never gets that identifier but a new one in each run, because macOS chooses which copy answers when such an app is opened again.

## What is where

| Folder | Holds |
| --- | --- |
| `Sources/ToolSupport` | What any tool may need: stop with a message, run a program, quit an app and wait, end what a tool started, use a temporary folder, clean up when interrupted |
| `Sources/LaunchChecking` | The launch check: its options, its rules and how it asks macOS |
| `Sources/check-launch` | The command |
| `Sources/check-launch-control`, `Sources/LaunchFixture` | The control and the program inside its apps |

A tool never stores or prints a key, certificate or password.

## License

MIT. See [LICENSE](LICENSE).

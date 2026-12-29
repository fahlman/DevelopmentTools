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
- Nobody should open the app's windows by hand while a `--no-window` check runs.
- It looks for windows only after the app has finished launching, and then about every 250 milliseconds. So it can miss a window that opens and closes again between two looks.
- Other copies of the app may be running, such as an installed one. The check looks only at the copy it launched. It notes which processes are running before each opening, and never quits one of those, even if macOS answers with it. When macOS gives no complete list of them, the check opens nothing and fails. It also fails when macOS answers with a copy that has no process number, and leaves that copy alone, because nothing shows that the check started it.
- The launched copy keeps its window state in a temporary folder, so the person's saved windows stay as they were. Everything else about the app is real: it uses its own settings and network as it always does. The one exception is an app that updates itself with Sparkle, which the check knows by its Sparkle framework or its `SUFeedURL`. The check passes it `-SUEnableAutomaticChecks NO`, so it neither checks for updates nor asks whether it may. When opening the app again starts a new copy instead of reaching the launched one, that copy gets the same protection, and the check fails and quits both.
- When macOS can't open the app, the check fails with its reason and shows no alert. Only Gatekeeper can still show one, for an app that was downloaded.
- Control-C, SIGTERM or a closed terminal window stops the check, which still quits the app.
- It can't see a menu bar icon, or the app's exit status.

## Checking a change to these tools

| Command | Shows | Needs the desktop |
| --- | --- | --- |
| `swift test -Xswiftc -warnings-as-errors` | Everything builds without warnings, the check's rules hold against a pretend app and clock, and the helpers work | No |
| `swift build && "$(swift build --show-bin-path)/check-launch-control"` | The real check accepts what it should on this Mac and, above all, can fail | Yes, for a minute or two |

The control makes four small apps in a temporary folder: one always opens a window, one opens it only when it is opened again, one never does, and one allows only a single copy of itself. The check must accept or reject each for the right reason, refuse the Applications folder (the control names an app that isn't there, so none can open) and window sizes that are too large to be exact, leave none of the apps running, quit the app even when it is interrupted, and leave alone another copy that it didn't start. A program that only reads the apps' files, as a backup does, must be left running too, even when the control ends that other copy. Whatever stops the control, it first ends its apps and that program and makes sure that they have ended, or says that it couldn't. A process it has seen counts as ended only when a complete list of the running processes no longer has it, and as left running only when macOS shows it, at that moment, still running the same file. The apps have no Dock icon, and their windows open behind the others.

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

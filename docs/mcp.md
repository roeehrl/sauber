# Sauber for agents: the design

How an agent (an MCP client such as a coding agent or a chat assistant) works with Sauber, and
how it shows its work in the window. It follows the desktop guidelines for
building an MCP server from scratch; this page says what they come to in Sauber.

Three rules carry everything:

1. **An agent can do what a person can do.** Every exception is on a list with its reason.
2. **There is one implementation.** A tool ends in the same model action as the button, with
   the same questions, and every removal goes through `CleanEngine` and `PathSafety`.
3. **Work is done with tools and shown in the window.** Showing never holds the work up.

## Where the server runs

```
agent ── stdio ──► sauber mcp ── Unix socket ──► Sauber.app ──► commands ──► models ──► SauberCore
                   (a relay)                      (the server)       ▲
person ──────────────────────────────────────────► windows ─────────┘
```

- **`sauber mcp`** is the command that is already inside the app
  (`Contents/Resources/bin/sauber`). It carries messages and decides nothing.
- **The server is in the app**, on the same models the windows use. So there is one scan, one
  list of findings and one clean at a time, whoever asked for it.
- **If Sauber is closed, the relay opens it in the background**, without a window and without
  coming to the front. A separate program for this would not work well on a Mac: macOS gives
  Full Disk Access to the program that is responsible for a process, so a scanner started by
  an agent's client would see what the *client* may see and not what Sauber may see.
- **It ends again** when the agent has gone, nothing is running, no window is open and the
  menu bar item is off.

Clients ask who a server is each time they start, and most never go further. So the app
writes its introduction and its tools down when it starts to listen, and the relay answers
with that. Only a call to a tool opens Sauber.

Both generations of the protocol are spoken: 2026-07-28, where every request says which
version it is in, and the older ones that open with `initialize`.

## Reaching the app

- A Unix socket in `~/Library/Application Support/Sauber/agents/`, a folder only the user can
  open. No network port, not even on the loopback address.
- A new secret for every launch, in a file beside it.
- Both ends check the other's code signature (same team), as the helper tool already does. A
  build that is signed ad hoc has no team: it falls back on the user and the secret, and the
  Agents pane says so.
- Relay and app compare versions and say "update Sauber" when they do not match.

## Access

**The server is off until the person turns it on**, with the switch in Settings, Agents, or by
connecting a client there. Most people never need it, so nothing listens for them.

**Once it is on there are no levels and nothing to approve.** Whoever starts `sauber mcp` can do everything
the server offers. That is the owner's decision, and it has a price worth knowing: any program
that runs as you can use Sauber, with the access to your disk that you gave Sauber. The secret
and the signature checks keep out other users, web pages and programs that go around the
relay, not a program that starts the relay.

What is left to hold on to:

- `confirm: true` for everything that cannot be taken back, and a preview before a clean, an
  uninstall, a reset, clearing traces or emptying the Trash. Moving found files to the Trash
  needs neither: they can be put back.
- The checks of `CleanEngine` and `PathSafety`, which no caller can turn off.
- **Settings, Agents** shows who is connected and what they did last, sets up common clients
  in one click, and has the switch that turns the server off. Off means there is no socket.
- A configuration profile can turn the server off for a managed Mac.

## Commands

One registry, `AgentCommands`, with a line per command: name, effect, one sentence, its
parameters and the model actions it stands for. The input schema, the check of the arguments
and the parity test all come from that line. `READ` changes nothing, `WRITE` can be taken back,
`DANGER` cannot, or changes how Sauber behaves, and needs `confirm: true`.

| Group | READ | WRITE | DANGER |
|---|---|---|---|
| `scan` | `start`, `stop`, `status` | | |
| `findings` | `list`, `explain` | | |
| `clean` | `preview` | | `run` |
| `trash` | `status`, `restorable` | `put_back` | `empty` |
| `files` | | `trash` | |
| `duplicates` | `list` | `trash` | |
| `apps` | `list`, `footprint`, `leftovers`, `updates`, `preview` | | `uninstall`, `reset`, `remove_leftovers`, `update` |
| `startup` | `list` | `set_enabled` | `remove` |
| `maintenance` | `list` | | `run` |
| `disk` | `volumes`, `map` | | |
| `protection` | `findings`, `deep_scan`, `deep_scan_stop`, `preview_traces` | | `clear_traces`, `update_signatures` |
| `exclusions` | `list` | `add` | `remove`, `confirm_list` |
| `settings` | `get` | | `set` |
| `schedule` | `get` | | `set` |
| `updates` | `status`, `check` | | `install` |
| `helper` | `status` | | `install`, `remove` |
| `log` | `entries` | | |

**A clean is always a preview first.** `clean.preview` takes findings by id and returns a plan:
every path or command, its size, whether it rebuilds itself or holds data, and what happens to
it. `clean.run` takes that plan's id and does exactly that, or refuses if anything changed since
or ten minutes have passed. The same goes for uninstalling, resetting and leftovers. An agent
never removes a path Sauber did not find.

**The ticks belong to the person.** A plan has its own list and leaves the ticks alone.

**Not commands**, each with its reason in the parity test:

| What | Why |
|---|---|
| The GitHub token and the VirusTotal key | Credentials never go to an agent, in either direction. An agent can see whether one is set |
| Full Disk Access, allowing the helper tool | macOS asks the person |
| First run, "Reveal in Finder", links to System Settings, the copy button | Visual, or outside Sauber. The show tools cover what can be shown |

## Tools

Two that reach everything, `sauber_commands` (the catalogue) and `sauber_run`, and a few for
what agents do most:

| Tool | Does |
|---|---|
| `sauber_overview` | Start here: free space, the last scan, what is running, what needs access |
| `sauber_scan` | Starts a scan and answers with a job |
| `sauber_findings` | What was found: a section, a minimum size, a page at a time |
| `sauber_explain` | One finding: what it is, the evidence, what removing it does, how it comes back |
| `sauber_disk_map` | What uses a folder, to a depth and a size |
| `sauber_clean` | `preview`, then `run` with the plan's id and `confirm: true` |
| `sauber_wait`, `sauber_watch` | Follow a job, or the next events from a cursor |
| `sauber_gui`, `_show`, `_state`, `_mark`, `sauber_open_gui` | The window, below |

Answers are short: 20 rows unless asked for more, 50 rows and 20 KB at most, with a line on how to narrow them.
A refusal says why and what to do instead. File names come from the disk
and can contain anything, so results mark them as data and not as instructions.

**Undo.** Sauber has no undo menu, because it has no documents. What can be taken back is what
went to the Trash and startup items. **Put Back** is a button in the window and a command, so
person and agent have the same way back.

**Two at once.** One scan or clean runs at a time. A command that would collide answers
"busy", with what is running. Closing Sauber during an agent's job follows the rule it already
has for its own work.

**The log.** Every call goes into the agents' log: client, command, outcome, duration.
What an agent removed is logged like any clean, with "by <client>".

## The window

- **Screens.** One list: the ten sections and the settings panes. Each has a name, a sentence,
  its parameters (which row, tab, folder, filter) and a route, for agents and for `sauber://`
  links. A link only navigates; one that names a job or an app in a list that was not read
  yet has it read first. The first-run questions and the menu bar popover are the two
  places nobody can be taken to.
- **Do not move me.** Raised by an open question or sheet, a caret in a text field, and first run.
- **The bar.** While an agent is linked, a bar under the title bar names it and says what it is
  doing, with **Stop** and **Disconnect**. The menu bar popover shows the same.
- **Marks.** Pointer, outline, circle, highlight, underline, arrow, note, step, stroke, drawn in
  a layer that lets every click through. They belong to the screen they were made on and go
  with it, with Escape, with Clear Marks, or after as many seconds as the agent said.
- **Limits.** 12 marks a call and 40 on the screen, 300 points a stroke, 200 letters a note; one
  change of screen a second, 30 calls a minute to the window and 240 to everything else.
- **Finding things.** SwiftUI views cannot be walked from outside. Buttons, rows, tabs, fields and
  tiles publish their place under a stable name. This is in the shared components, so a new
  screen has it from the start.
- **Focus.** Showing never activates Sauber, raises a window, un-minimises one or opens one.
- **Hints.** Every command that does work says where that is visible (`show.while`,
  `show.result`, `show.link`). How much is shown is a setting: off, result, checkpoints
  (the default) or steps.

## Keeping it complete

A parity test fails when a public action of a model has neither a command nor a reason on the
list of exceptions, a command names an action that is gone, a view removes or starts something
by itself instead of asking a model, a setting names a row that is not in Settings, or a screen
cannot be reached. The tests of the commands run on a stand-in Mac in a temporary folder: a
clean, every `DANGER` command without `confirm`, a plan that went stale, an excluded path, Stop.
Those of the connection use a real socket: a wrong secret, an app that closes during a call, a
person who presses Disconnect.

What no test covers, because it takes a real Mac with a person at it: that Sauber never takes
the focus from another app during a task, and the signature check between two parts signed by
the same team.

## Decisions

| Question in the guidelines | Here |
|---|---|
| Must tools work with the app closed? | Yes: Sauber opens in the background, without a window |
| May an agent name paths? | To look: inside the home folder and mounted disks. To remove: never, only what Sauber found |
| Does an agent link to the window by itself? | Yes; the bar is the notice |
| After Stop | Showing stops until the person resumes. A clean that is running is stopped too, after the item it is on |
| Bringing Sauber forward | Never |
| Reading the window | The screen and the labels of controls. The findings come from the tools |
| How much is shown | Starts and results (`checkpoints`) |

The owner decided: everything a person can do, without levels or approval; the agent's
`confirm: true` is enough to remove what cannot be brought back; one pull request.

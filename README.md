<p align="center"><img src="docs/assets/icon.png" width="112" alt=""></p>
<h1 align="center">Sauber</h1>
<p align="center"><b>See what's filling your Mac, and clear what's safe to clear.</b></p>
<p align="center">
  <a href="https://github.com/roeehrl/sauber/releases/latest"><b>Download for Mac</b></a>
  · free and open source · macOS 15 or later, Apple silicon and Intel
</p>

<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: light)" srcset="docs/assets/overview-light.png">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/overview-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-light.gif">
  <img src="docs/assets/hero-dark.gif" alt="Sauber scans a disk and draws it as tiles. 28.4 GB is safe to clear. It says why one item can go, then clears it, and 69.6 GB is free instead of 41.2 GB.">
</picture>

Your Mac says the disk is full, and it is hard to tell why. Sauber draws the whole disk as
one picture: what to keep, what is worth a look, what is safe to clear, and what is free.
Then it tells you, in plain words, why each thing can go.

- **One picture, one button.** Scan, look, choose Clean. Nothing is removed before that.
- **It says why.** Every item explains what it is and what happens when it goes.
- **It leaves your things alone.** For a clean, only what your Mac makes again is ticked for
  you. Your own files wait until you choose them, and then go to the Trash, where Sauber can put
  them back. In Duplicates it ticks the spare copies of identical files; one always stays.
- **No account, no analytics, no ads.**
- **In your language.** English, German, Spanish, French, Italian, Japanese, Brazilian
  Portuguese, Russian and Simplified Chinese. It follows your Mac's language.

<img src="docs/assets/why.png" alt="The cache of a music app, 6.6 GB. Beside it: why it is safe to clear, and what happens when it goes">

## Start

1. [Download the latest version](https://github.com/roeehrl/sauber/releases/latest), open it
   and drag Sauber to Applications.
2. Open Sauber. It asks for Full Disk Access, because macOS otherwise hides most of what
   fills a disk: it opens System Settings at the right page and shows the one switch to turn
   on. You can also scan without it and see less.
3. Choose **Scan**. It takes about a minute and only reads.
4. Look at what it found, and choose **Clean** if you agree. You see what is being removed,
   and **Stop** ends it after the item in hand.

## What else it does

<table>
<tr>
<td width="50%"><img src="docs/assets/large-files.png" alt="Large and old files, with the date each was last opened"><br>
<b>Large &amp; Old Files.</b> Big things you have not opened for a year. Nothing is ticked for you.</td>
<td width="50%"><img src="docs/assets/disk-map.png" alt="A map of the home folder, each folder a block"><br>
<b>Disk Map.</b> Every folder as a block, as large as what it holds.</td>
</tr>
<tr>
<td><img src="docs/assets/applications.png" alt="Apps with their size and when they were last opened"><br>
<b>Applications.</b> Remove an app together with what it would leave behind.</td>
<td><img src="docs/assets/startup.png" alt="What opens at login and runs in the background"><br>
<b>Startup Items.</b> What starts by itself, who made it, and a switch to stop it.</td>
</tr>
</table>

There is also **Duplicates** (one copy always stays), **Maintenance** (the few tasks that
still do something on a current Mac), a **Protection** check, a menu bar item, and a scan
every week if you want one.

## Questions

**Will it delete my photos or documents?**
Never on its own. Your own files move only when you choose the button for them, and then they
go to the Trash. Sauber refuses to touch photo libraries, mail, messages, passwords and cloud
folders at all.

**What does "safe to clear" mean?**
Copies and leftovers that your Mac or an app makes again when it needs them, such as
pictures a website already sent you once, old reports, and installers of updates that are
long installed. These are deleted right away, because that is what gives the space back.

**Will my Mac be faster?**
Do not expect it. A nearly full disk does cause trouble, and Sauber helps with that. It is
not a tune-up.

**Why does it need Full Disk Access?**
macOS keeps every app out of other apps' folders until you allow it. Without it Sauber cannot
see most of what it could clear.

**Does anything leave my Mac?**
Nothing about your files. Sauber asks GitHub for new versions of itself if you say yes to
that, and looks up whether your apps have updates. The Protection section can check a
program with VirusTotal, which is off until you turn it on.

**Is it a virus scanner?**
No. The Protection check looks at Apple's own protections, at who signed your apps and at
what starts by itself. Blocking malware is macOS's job.

**Which Macs does it run on?**
A Mac with Apple silicon or Intel, and macOS 15 or later.

## How it keeps your files safe

- Every removal goes through one checkpoint. It refuses protected places (keychains, mail,
  messages, photo libraries, cloud folders, SSH keys and more), whole top-level folders, and
  anything reached through a link.
- A virtual machine is never selected for you, and one that is running is left alone.
- Nothing is removed from an app that is running.
- Every clean is written to a log, with each path and its size.
- The helper tool, which some maintenance tasks need, does a short, fixed list of jobs and
  checks each request again itself.
- An update is installed only after its signature, checksum and developer have been checked.

Found a security problem? Please see [SECURITY.md](SECURITY.md).

## For developers

If you build software on your Mac, a **Developer** section appears after a scan. It finds
package caches, Xcode data, stale build folders, containers, virtual machines, Android
emulators, the caches of AI tools, and git worktrees that are merged and left behind. Rows
that hold data are marked and never selected.

- **Worktrees** count as merged when their commits are in the main branch, when the main
  branch has the same changes as commits of its own (rebase), or as one commit (squash). All
  of that is read from the repository on your Mac; nothing is fetched. One that is merged,
  with nothing unsaved, is selected after a day without use. A worktree with
  unsaved files, a rebase or bisect left half-way, or a commit that is on no branch is never
  offered.
- **Containers** are offered for the reason they look left behind: never started, left by a
  test run, started from a project folder that is gone, or stopped long ago. One that
  stopped recently or that Docker restarts by itself is kept. Every Docker on the Mac is
  read (a second Colima profile, for example), and Docker is never started to look inside.
- **Virtual machines** of Lume, Lima, Tart, UTM, Parallels, VMware, VirtualBox and
  VirtualBuddy are listed with their size, and never selected for you: nothing brings one
  back. Running ones are left out. Old installer images their tools downloaded are selected.
- **Android emulators.** Their quick-boot snapshots and the system images no emulator uses can
  go. The emulators themselves hold data, so you choose those.
- **Simulator runtimes** are selected when no simulator is made for them, nothing used them
  for a while, and a newer one is installed.

![The Developer section](docs/assets/developer.png)

### The command line

```sh
S=/Applications/Sauber.app/Contents/Resources/bin/sauber
$S scan            # what a scan finds, as a table (--json for JSON)
$S clean --dry-run # what a clean would remove, without removing it
$S update --check  # whether a newer version exists
```

### Agents

Sauber can be an MCP server: a coding agent or a chat assistant can then scan, explain and
clean with it, and you see its work in the window. It is **off** until you turn it on or
connect an agent in Settings, Agents.

![An agent at work: a bar names it and has a Stop button, and its note points at what can go](docs/assets/agent.png)

For a client that is not listed there:

```json
{ "mcpServers": { "sauber": {
    "command": "/Applications/Sauber.app/Contents/Resources/bin/sauber", "args": ["mcp"] } } }
```

Once it is on, a connected agent can do everything you can do in Sauber and is not asked
again. So can any program that runs as you and starts that command. What stays: a preview
before a clean, a `confirm` for what cannot be taken back, the checkpoint above, and a
**Stop** button while an agent works. [docs/mcp.md](docs/mcp.md) has the design.

### With LD Manager

[LD Manager](https://github.com/roeehrl/ldmanager), by the same maker, edits launch agents and
daemons and says why one fails. With both installed, each opens the other at the right place:

```text
sauber://startup?label=com.example.report
sauber://applications?bundle=com.example.app
```

### Build it

You need Xcode 27.2 (Swift 6.4). There are no other dependencies.

```sh
swift test                                 # the tests
.build/debug/SauberApp --demo              # the app on made-up data; touches nothing
.build/debug/SauberApp --snapshot shots    # every screen drawn to a PNG
scripts/build-app.sh                       # dist/Sauber.app, ad hoc signed
```

An ad hoc build runs, but macOS forgets Full Disk Access on every rebuild and the helper tool
cannot be installed. For daily use, name a certificate in `SIGN_IDENTITY`.

`EDITION=appstore scripts/build-app.sh` builds a sandboxed edition for the Mac App Store,
which looks only inside your home folder. [docs/app-store.md](docs/app-store.md) says what
differs. Releases are signed and notarized on the maintainer's Mac with `scripts/release.sh`.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) says how the code is laid out, and
[CONTRIBUTING.md](CONTRIBUTING.md) how to help.

## Licence

[Apache License 2.0](LICENSE). Mac, macOS, Finder, iMovie, GarageBand, Keynote,
Pages, Numbers and Xcode are trademarks of Apple Inc. Other names and app icons belong to their
owners. Sauber is not affiliated with any of them.
The pictures show made-up data.

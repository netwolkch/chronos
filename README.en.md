<p align="center">
  <img src="docs/bilder/symbol.png" width="112" alt="Chronos icon: a ring made of segments">
</p>

<h1 align="center">Chronos</h1>

<p align="center">
  <strong>Find what you have seen on your Mac.</strong><br>
  Chronos remembers what was on your screen and makes it searchable. Everything stays on your Mac unless you turn on the AI.
</p>

<p align="center">
  <a href="README.md">Deutsch</a> · <strong>English</strong>
</p>

<p align="center">
  <a href="https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip">Download for Mac</a> ·
  <a href="https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe">Download for Windows</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#windows">Windows</a> ·
  <a href="docs/technik.md">Technical documentation (German)</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/bilder/suche-dunkel.png">
  <img src="docs/bilder/suche-hell.png" alt="Searching for “velotour”: four results from Calendar, Preview, Notes and Mail on the left, the matching screen with the word highlighted on the right">
</picture>

Last week's website, the number from a presentation, the message you can no longer find: you have seen it, but you don't remember where. In Chronos you search for a word and see the screen as it was. The app speaks English and German, the screenshots here show the German version.

## What Chronos can do

- **Search:** Finds German and English text that was readable on the screen, including in images and PDFs. Narrow it down by time and app.
- **Go back in time:** The timeline shows your day, coloured by app. Move the mouse over it or step back frame by frame.
- **Find it again:** Put a bookmark with a note at a point in the timeline and jump back to it later.
- **Day overview:** How long was each app and window in front? Copy it or save it as CSV for your timesheet, without any AI. On the Mac there is also a prototype by project: on click, AI suggests an assignment, and Chronos remembers your corrections.
- **Ask AI, if you like:** With your own AI access (e.g. Langdock, Anthropic or OpenAI) you can ask full questions such as “What did I work on yesterday?” and get answers with references. This is off by default.
- **Reuse:** Select and copy text straight from an old frame, or save the frame as a PNG.
- **Pause:** For 15 minutes, an hour, until tomorrow morning or until you resume.
- **Exclude:** Apps and private windows that should never be recorded. Password apps and private browser windows are excluded from the start.
- **Delete:** The last 15 minutes or the last hour, right from the menu.
- **Clean up:** Deletes old recordings by itself, by default after a year or above 180 GB.

Chronos lives in the menu bar and adapts to light and dark mode.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/bilder/zeitleiste-dunkel.png">
  <img src="docs/bilder/zeitleiste-hell.png" alt="Timeline of a morning: the screen at 09:05, below it coloured sections per app and a small preview">
</picture>

## Your data

- **Everything stays local unless you turn on the AI.** Otherwise your recordings and texts never leave the Mac, and text recognition runs on your Mac too. If you turn on the update check, Chronos asks GitHub for a new version once a day. It is off by default.
- **The AI gets text excerpts, never images.** They go to the service you enter, and only when you ask a question. What was sent is listed below each answer. You can exempt apps and windows, see [AI and privacy (German)](docs/technik.md#ki-fragen).
- **No sound.** Chronos takes pictures, not audio recordings.
- **Only one required permission:** screen recording. Chronos cannot control your Mac.
- **Locked means paused.** Chronos records nothing while the screen is locked or the screen saver is on.

> [!IMPORTANT]
> Chronos does not encrypt the recordings itself. Turn on FileVault so they are protected on disk. The setup checks this for you.

Your screen often shows other people's data too. Before using Chronos at work, make sure you are allowed to record it.

## Installation

You need a Mac with Apple silicon and macOS 26 or later. For Windows see [Windows](#windows).

1. Download [`Chronos.zip`](https://github.com/netwolkch/chronos/releases/latest/download/Chronos.zip) (always the latest version), unpack it and move `Chronos.app` to the Applications folder.
2. Open Chronos. macOS blocks the first launch because the app has not been checked by Apple.
3. In System Settings › Privacy & Security, click “Open Anyway” at the very bottom.
4. Follow the setup. In System Settings, the entry for screen recording is called “Chronos Aufnahme”.

Prefer to build it yourself? It takes three commands, see [Build it yourself (German)](docs/technik.md#selbst-bauen).

> [!NOTE]
> Chronos is a young project. So far the finished release has been running on two Macs.

## Usage

| Key | What happens |
| --- | --- |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>F</kbd> | Open search (can be changed) |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Z</kbd> | Open the timeline (can be changed) |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | Open Ask AI (can be changed, only with AI set up) |
| <kbd>↩</kbd> | Show the result in the timeline |
| <kbd>←</kbd> <kbd>→</kbd> | One frame back or forward, ten with <kbd>⇧</kbd>, to the next app change with <kbd>⌥</kbd> |
| <kbd>⌘</kbd> <kbd>C</kbd> | Copy the text selected in the frame |
| <kbd>⌘</kbd> <kbd>N</kbd> | In Ask AI: new question |
| <kbd>⌘</kbd> <kbd>D</kbd> | In the timeline: set and find bookmarks |
| <kbd>Esc</kbd> | Close the window |

Search more precisely:

| Input | Finds |
| --- | --- |
| `"Reservation Hotel"` | exactly this sequence of words |
| `velo*` | all words starting with this |
| `velotour -hotel` | velotour, but without hotel |
| `velotour app:mail` | only in Mail |

**Set up the AI:** Open Settings › AI, turn it on, enter an API key and choose a model. The Ask AI view then appears.

**Recorded something by mistake?** In the menu bar menu, choose “Delete Recent Recordings”. Chronos deletes whole 5-minute blocks and tells you beforehand where they start. Other periods can be deleted in Terminal, see [Delete a time range (German)](docs/technik.md#terminal).

## Windows

Chronos is also available for Windows 11 on Intel and AMD, on a par with macOS: search, timeline, Ask AI, pause and exclusions, with the same version number.

1. Download [`Chronos-Setup.exe`](https://github.com/netwolkch/chronos/releases/latest/download/Chronos-Setup.exe) (always the latest version) and run it. Installing just for yourself needs no administrator rights.
2. If Windows warns you because the setup is not signed: “More info” › “Run anyway”.
3. Follow the setup. Recording only starts once you agree.

What differs from the Mac:

- **Private browser windows are recorded.** If you don't want that, add “InPrivate” to the exclusions, for example. For Chrome, the only way is to exclude the whole browser. Password apps are excluded from the start here too.
- **Keyboard shortcuts:** <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>Win</kbd> plus the same letters as on the Mac: <kbd>F</kbd> for search, <kbd>Z</kbd> for the timeline, <kbd>S</kbd> for Ask AI. Bookmarks in the timeline: <kbd>Ctrl</kbd> <kbd>D</kbd>.
- **Encryption:** BitLocker takes the place of FileVault in protecting the recordings on disk. Turn it on.

For IT departments: the setup can be [installed unattended for the whole device (German)](docs/technik.md#installieren-und-aktualisieren).

## Learn more

The detailed documentation is in German:

- [Technical documentation](docs/technik.md): architecture, data storage, signing, tests, releases
- [Windows: decisions, limits and test list](docs/windows-annahmen.md)
- [Possible next steps](docs/naechste-schritte.md)
- [Testing Chronos](docs/beta-test.md)

Found a vulnerability? Please [report it privately](SECURITY.md), not as an issue.

## License

Chronos is licensed under the [Apache License 2.0](LICENSE). It grants no rights to the names and logos “netwolk” and “Chronos” ([NOTICE](NOTICE)). Third-party components shipped with it: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

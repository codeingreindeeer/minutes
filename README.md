# Minutes

A Mac app that records meetings, in the room or online, and transcribes them
into text you can copy. Apple Intelligence gives every recording a name that
says what it was about. Everything runs on the Mac: no account, no cloud, no
subscription.

## What it does

- **Records the microphone and, optionally, every other app** (Zoom, Teams,
  Meet, a browser) at the same time, as two separate tracks.
- **Pause and pick up later.** Pausing switches the microphone off; Resume
  carries on in the same recording, now or days later, also after quitting
  Minutes. Quitting while recording pauses. Only Finish starts the
  transcription.
- **Mute the microphone** (⇧⌘M) without stopping: the recording, the clock
  and the sound from other apps carry on, and the microphone track gets
  silence, so a side conversation stays out of the transcript. Every part
  starts unmuted.
- **Always within reach while recording:** a small floating control (time,
  mute, pause or resume, finish, open the window) that stays above other
  windows and full-screen meetings, and a menu bar item with the same controls
  and the running time. Drag the floating control by anything but its buttons
  to anywhere on any display; it stays where you leave it. Turn it off in
  Settings or the menu bar.
- **Detects the language by itself.** With the language on Automatic, Minutes
  listens to the start of the recording in your languages, one by one, until
  it clearly understands one (or keeps the one it understood best), then
  transcribes all of it in that language.
- **Transcribes on the Mac** with Apple's Speech framework, in about a tenth of
  the recording's length.
- **Knows who spoke** in online meetings: the microphone is "Me", the other
  apps are "Others". Without headphones the microphone also hears the other
  side through the speakers; those echoes are found and removed.
- **Names each recording with Apple Intelligence** in the language of the
  meeting, for example «Plan for sommersesongen» or "New booking page for
  the website". Edit the title to keep your own; it is never
  replaced.
- **Adds punctuation where the transcriber doesn't.** Norwegian dictation
  comes back without full stops or commas. Apple Intelligence suggests them,
  and only the punctuation and capitals of words it kept unchanged are used,
  so the words in the transcript are always exactly what was recognised.
- **Copy** the whole transcript with ⇧⌘C, with or without timestamps, headed
  by the date and time it was recorded, or select any part of it. ⌘F finds text; click a timestamp to play from there.
- **Upload recordings** (Voice Memos, Zoom recordings, any audio or video
  file) with the Upload button or ⌘O, by dropping them on the window or the
  Dock icon, or with Open With > Minutes in Finder.
- **Open in Claude, ChatGPT, Gemini or Perplexity** (⇧⌘L) puts the
  transcript into the AI's message box: typed in when it fits (Claude and
  ChatGPT), otherwise on the clipboard with a notice to press ⌘V. For Claude,
  an optional command from Settings (a skill's slash command, for example) is
  typed in first. Nothing is sent until you press Return. The arrow next to the button picks another AI.

| Shortcut | |
| --- | --- |
| ⌘R | Record, pause, resume |
| ⇧⌘R | Finish and transcribe |
| ⇧⌘M | Mute or unmute the microphone |
| ⌘N | Finish what is open and start a new recording |
| ⌘O | Upload recordings |
| ⇧⌘C | Copy transcript |
| ⇧⌘L | Open in Claude (or the AI chosen last) |

## Languages

Automatic chooses between the languages listed in System Settings, General,
Language & Region.
Add a language there and Automatic considers it too. A recording in one fixed
language can be set in the toolbar instead, and any recording can be
transcribed again in another language from the More menu.

English, German, French, Spanish, Italian, Portuguese, Japanese, Korean and
Chinese use Apple's long-form transcriber. Norwegian Bokmål, Danish, Swedish
and the other dictation languages use Apple's dictation transcriber.

Apple Intelligence (naming and punctuation) needs Apple Intelligence turned on
in System Settings. Without it, recordings are named after their first words.

## Permissions

The first recording asks for two permissions:

1. **Microphone.**
2. **System Audio Recording**, for sound from other apps. This is narrower
   than Screen Recording: Minutes never sees the screen.

If one was declined, turn it on in System Settings, Privacy & Security. When
sound from other apps was switched on but nothing arrived, the recording says
so and links to the setting.

## Open in Claude and other AIs

| AI | How the transcript gets there |
| --- | --- |
| Claude | Typed into a new chat in the Claude app (or claude.ai) when it is under 14,336 characters, about 15 to 20 minutes of speech. Longer ones: the command is typed in and the transcript is on the clipboard. |
| ChatGPT | Typed into a new chat on chatgpt.com when the address stays under 8,000 characters; otherwise on the clipboard. This uses ChatGPT's undocumented `?q=`, which may change. |
| Gemini, Perplexity | On the clipboard; the site opens and you press ⌘V. Gemini has no way to pass text in, and Perplexity's runs a search straight away. |

The transcript always goes on the clipboard too, starting with one line on
what it is (title, date, length, language). The Claude command can be changed
or left empty in Settings.

## Where recordings are kept

`~/Library/Application Support/Minutes/Recordings/`, one folder per
recording with `recording.json` (title, transcript) and the audio as `.m4a`
(about 29 MB per hour per track; a resumed recording has one file per part). Settings has a button that opens the folder.
Moving a recording to the Trash moves its folder to the Trash.

## Download and updates

Download `Minutes-x.y.zip` from the
[latest release](https://github.com/codeingreindeeer/minutes/releases/latest),
unzip it and move Minutes to your Applications folder.

Minutes isn't notarised by Apple, so the first time it opens macOS says it
can't check it for malware. Click Done, open System Settings, Privacy &
Security, and click Open Anyway next to Minutes. This is needed again after
each update, and macOS asks for the microphone and system audio again too,
because each version is signed locally.

Once a day Minutes asks GitHub whether there is a newer release. If there is,
it asks whether you want it (never in the middle of a recording): Download
opens the release page, where you download it and replace Minutes the same
way. Your recordings are kept. Later asks again the next day; Skip This
Version waits for the one after. Check for Updates… in the Minutes menu checks
straight away, and Settings can turn the daily check off. The request only
asks GitHub for the latest release; nothing about you or your recordings is
sent.

### Publishing a release

```
scripts/release.sh 1.1            # release notes written by GitHub from the commits
scripts/release.sh 1.1 notes.md   # your own release notes
```

Run it on `main`, in step with GitHub and with nothing uncommitted. It sets
the version, builds a Release copy, zips it, commits and tags `v1.1`, pushes,
and creates the GitHub release with the zip attached. That release is what
the update check finds.

## Building

Needs Xcode 27 and macOS 26 or later. Open `Minutes.xcodeproj` and press Run,
or from Terminal:

```
scripts/build.sh --open
```

That builds a Release copy and installs it in `~/Applications`. The scripts use
`/Applications/Xcode.app` even when `xcode-select` points at the Command Line
Tools.

The app is signed to run locally only. macOS may ask for the microphone again
after a rebuild, because a locally signed app looks new to it each time. To
stop that, open the project in Xcode and choose your Apple ID team under
Signing & Capabilities.

### Checking transcription without the app

```
scripts/check.sh                   # Norwegian and English tests with `say`
scripts/check.sh meeting.m4a       # your own file, language detected
scripts/check.sh meeting.m4a nb-NO # your own file, fixed language
```

This builds `Tools/minutes-check` from the app's own model and processing code
and prints the transcript and the suggested title. Set `MINUTES_DEBUG=1` to see
what Apple Intelligence suggested for punctuation.

## How it fits together

| Folder | |
| --- | --- |
| `Minutes/Audio` | Microphone (`AVAudioEngine`), other apps (Core Audio process tap), mono AAC writer, level meters, playback |
| `Minutes/Processing` | Language detection, transcription (`SpeechAnalyzer`), "Me"/"Others" merging and echo removal, punctuation, naming (`FoundationModels`) |
| `Minutes/Model` | The recording format and the folder-per-recording store |
| `Minutes/App`, `Minutes/Views` | SwiftUI window, floating control, menu bar item, settings |

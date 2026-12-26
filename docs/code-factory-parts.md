# Code Factory parts

A Code Factory is the set of scripts and standing agents that keep coding agents at work on a machine. This page is version 1 of the small files that let the LOAD tab show each of those parts on its machine's card, with a light. Seat Gauge only reads them: it starts, stops and changes nothing.

## The folder

`~/.local/state/code-factory/parts/` on each machine, one `<part>.json` a part. No folder, no section. An empty folder is enough to show the machine's directors and orchestrators (below).

Write each file whole: to a temporary name that does not end in `.json` in the same folder, then rename it over the old one, readable by you alone (600). Write it again at every check, changed or not: the file's modified time is when the reading was taken. Seat Gauge reads the first 40 `.json` files by name and up to 4,096 bytes of each. It passes over links.

```json
{
  "version": 1,
  "name": "Example watcher",
  "project": "example",
  "kind": "script",
  "pid": 4242,
  "last_worked": "2026-01-01T09:30:00Z",
  "interval_seconds": 3600,
  "says": "12 checks, no alerts",
  "alerts": true,
  "hears": "the orchestrator",
  "state": "ok"
}
```

| Field | What it says |
| --- | --- |
| `version` | `1`. Required. |
| `name` | What the list calls it, up to 60 characters. Required. |
| `kind` | `script` or `agent`. Required. |
| `state` | What the part says of itself: `ok`, `warn`, `failed`, or `off` for off on purpose. Required. |
| `project` | The project it works for, or `null`. |
| `pid` | Its process number, or `null` for one with no standing process, such as a scheduled job. |
| `last_worked` | When it last did something useful, in UTC, proved by its own output. Not when it was last seen running. |
| `interval_seconds` | How long it may go without useful work and still be well, 60 to 604800. Left out, one hour. |
| `says` | One short line, up to 160 characters. |
| `alerts`, `hears` | Whether it gives alerts (left out, `false`), and who gets them, or `null` for nobody. |

## The lights

The first line that fits decides. When the machine did not answer its last read, every part that is not off is `old`. Each light has its own shape and a word, so none rests on colour alone.

| Light | Word | When |
| --- | --- | --- |
| amber triangle | `unreadable` | The file is broken, or of a version this Seat Gauge does not know. It shows by its file's name. |
| grey ring | `off` | It is off on purpose. |
| red cross | `gone` | It names a process, and the machine runs none by that number. Seat Gauge checks this itself at every read. |
| grey ring | `old` | The file has not been written for the part's own interval. |
| red cross | `failed` | It says it failed. |
| red cross | `unheard` | It gives alerts and nobody hears them. |
| amber triangle | `warning` | It says something needs a look. |
| amber triangle | `late` | It has not worked within its interval. A running process alone is never green. |
| green dot | `ok` | It worked within its interval. |

The machine's header carries one light for all of them: red when any part is red, green only when every part that is not off is green, grey when none is on or every reading is old, and amber otherwise. Beside a red or amber light it counts the parts that failed, and those that are late or need another look.

The list takes the place of the machine's bars or lines while the pointer or the keyboard is on its card. Up and Down scroll it from the keyboard, and VoiceOver reads each part from the light in the header.

It runs red, amber, `old`, green, then `off`, and by name within each.

`machines.json` holds everything the list shows, and Seat Gauge copies it to every other Mac on its list, so keep client names and anything private out of these files.

## Directors and orchestrators

On a machine with the folder, the list also holds one line for each herdr workspace that runs an agent and whose label contains "Director" or "Orchestrator", by that label. A part file of the same name takes its place. herdr says what an agent is doing now and not when it last worked, so the time is when Seat Gauge last saw it working, and starts again when the app does. One that waits on a person is `warning`. No other workspace's name is kept in this list.

## For agents

`machines.json` carries the same list as `parts`, and the one light as `parts_light`; see [For agents](../README.md#for-agents).

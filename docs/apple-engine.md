# The Apple engine: the Mac's own model as a local engine

Recent Macs carry a small language model that Apple ships with macOS. Using
it costs nothing per call, and what it reads does not leave the Mac.

`apple-engine` is a small program that gives that model the same doorway
that Ollama or LM Studio give a local model: a web address on the Mac itself
that speaks the OpenAI chat format. Anything that can talk to those can talk
to it: the [hub](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/wiki/The-Hub)'s relay, a server of your own, a script.

## What has been checked

- **Checked, on Linux, with a stand-in for the model:** the server builds
  without warnings and passes 36 checks (`bash tests/apple-engine.sh`). They
  cover what it answers, what it refuses, its key, its log, and one full turn
  in which the hub's own engine runner asks it and posts its reply.
- **Not checked:** the part that calls Apple's model
  (`Sources/apple-engine/AppleModel.swift`, about 80 lines). It is compiled
  only on a Mac. It was written from Apple's documentation and has never
  been built or run. Expect to fix a line or two on the first build. It
  keeps to the plainest calls Apple documents, to make that less likely.
- **Not known:** whether a program built this way needs anything more from
  Apple to use the model, such as being signed. Apple's pages that were read
  do not say.

## What it needs

- A Mac with Apple silicon and macOS 26 or later.
- Apple Intelligence switched on in System Settings, and its model
  downloaded.
- Xcode, to build it. Nothing else is downloaded: it has no dependencies.

## Build it and try it

```
cd apple-engine
swift build -c release
.build/release/apple-engine
```

It says `listening on 127.0.0.1:11535` and whether the model is ready. In
another Terminal window:

```
curl http://127.0.0.1:11535/health
curl http://127.0.0.1:11535/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages": [{"role": "user", "content": "Say hello in five words."}]}'
```

To try the server without the model, on any machine: add `--stub`.

Options: `--port 11535`, `--key-file PATH` (see "What it is careful
about"), `--context-tokens 4096`.

## What it answers

| Address | What it does |
| --- | --- |
| `GET /health` | Says whether the model can be asked now, and if not, why. |
| `GET /v1/models` | Lists its one model, `apple-on-device`. |
| `POST /v1/chat/completions` | Asks the model. Takes `messages`, and optionally `temperature` and `max_tokens`. |

If the request asks for the hub's reply form (`to` and `text`), the model is
held to that form by Apple's framework, so even a small model cannot write
something the hub cannot read.

It does not offer streaming, tools, images, or any other reply form. It
says so with a `400` and a reason.

## Limits to know

- **It is a small model with a small memory.** Apple gives its context as
  4,096 tokens for the instructions, the request and the reply together.
  That is about three pages. A request that does not fit gets a `413`.
- **One request at a time.** A second caller waits.
- **No token counts.** The answer has no `usage`, because the server does
  not know the true count and does not invent one.
- **Nothing is remembered** between requests.
- **The model changes with macOS.** Apple says to test again after an
  update.

## Using it from a server of your own

It is plain HTTP on the Mac's own address, so any language can call it with
one `POST`, as in the `curl` line above. A program that already talks to
OpenAI, Ollama or LM Studio needs only its address changed to
`http://127.0.0.1:11535/v1`.

A program on another machine cannot reach it, on purpose. To share it, put
your own server in front of it on the Mac, and let that server decide who
may ask.

## Connecting it to the hub

The hub's machines cannot reach your Mac, so the relay is used: see
[`relay.md`](relay.md). In the relay's settings:

```json
{ "engine": "apple", "model": "apple-on-device",
  "address": "http://127.0.0.1:11535", "key_file": "", "thread_chars": 6000 }
```

`thread_chars` tells the relay to send this engine only about 6,000
characters of a thread, because of the small context. That figure is an
estimate and has not been tried against the model. Raise or lower it by what
you see: `413` in the server's log means too much was sent.

The engine also needs an entry in the hub's register, and a profile. A first
profile is in [`agents/apple.md`](../agents/apple.md). Neither is done:
`apple` is not connected.

## Keeping it running

To have macOS start it at login and restart it if it stops, save this as
`~/Library/LaunchAgents/org.agent-heaven.apple-engine.plist`, with the path
to where you built it, then run
`launchctl load ~/Library/LaunchAgents/org.agent-heaven.apple-engine.plist`.
This file has not been tried.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>org.agent-heaven.apple-engine</string>
  <key>ProgramArguments</key>
  <array><string>/PATH/TO/apple-engine/.build/release/apple-engine</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>/tmp/apple-engine.log</string>
</dict>
</plist>
```

## What it is careful about

- **It listens on the Mac's own address only** (`127.0.0.1`). Nothing on the
  network can connect to it.
- **A web page cannot use it.** A request that comes from a browser page, or
  that names another host, is refused.
- **A key, if you want one.** Without a key, any program running on the Mac
  can ask the model. With `--key-file`, each caller must send the key.
- **Its log has no content.** One line per request: the time, the path, the
  answer's code and how long it took. Never what was asked or answered.
- **Errors do not repeat the request.** A failure is reported by a short
  name only.

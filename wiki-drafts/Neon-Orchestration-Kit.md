The Neon Orchestration Kit is the set of instructions for running the first demo of the [Neon Game Orchestration Plan](Neon-Game-Orchestration-Plan) in Orca. It holds the game brief, the director's prompt and the commands.

> **Untested.** The commands come from Orca's documentation, read on 1 January 2027. Orca changes often, so check them with `orca skills get orchestration --full` first.

## Before the demo

1. Run `orca status --json`. If orchestration is off, look under Settings, Experimental.
2. Check that Antigravity, Codex and Claude Code are each signed in. `agy models` lists the exact name for Neon.
3. Make an empty Git repository for the demo, with nothing private in it and no keys.
4. Keep approvals on. Run no more than two builders at once.

## The game brief

Save this as `BRIEF.md` in the demo repository. Every team gets the same text.

```text
NIGHT FLIGHT
You are a heron, out over a small city park at dusk. Other creatures are
about. Fly, land beside someone, and find out who they are. This is a game of
wandering and meeting, played in character. There is no score, no timer and
no way to lose.

The player
- Begins by choosing who they are tonight: a name, one thing they can offer
  and one thing they could use. Each is picked from a short list.
- Flies with simple, assisted controls, by keyboard or touch.

The characters
- Three to meet, each with a look, a way of moving, a voice in writing, one
  offer, one need, and something they only say if you stay and listen.
- Short written conversations with choices. All lines are written in advance.
  No live AI model and no connection to the internet.

The exchange
- If what you offer suits what they need, or the other way round, you may
  agree to swap an hour. An hour is an hour, whatever the work. Either side
  may say no, and nobody is worse off.
- Not everyone matches you. Meeting them is still worth the landing.
- At least one match is between two of the characters. You can introduce them.

The evening
- A lamp lights near each character you have met. It is a memory, not a point.
- When the player lands on the pond, the evening ends. Whoever they met
  gathers there, and the last page tells what was promised between whom.
  There is a good ending even if nothing was promised.
- About five minutes, or longer for someone who likes to wander.

How it is made
- Plays in a browser from index.html. Three.js, stored in the repository.
  No other downloads, no outside art.
- The characters and their lines sit in one file, so a person can rewrite them.
- The heron flaps, glides, banks and lands. It is built from simple jointed
  parts with keyframed clips, and its glTF export plays when reopened elsewhere.
- In the first 30 seconds, someone watching without sound should want a turn.
- Smooth on an ordinary laptop. No errors in the console.

Cut first if time is short: feathers, water reflections, realistic flight,
detailed scenery, then the third character. Keep: readable wingbeats, easy
steering, two characters worth meeting, one exchange, and the ending.

Finish: the playable game is on the main branch before time runs out.
```

## The director's prompt

Open the repository in Orca, start an Antigravity agent set to Gemini 4 Neon, and paste this.

```text
You are the director of a small game studio. Read BRIEF.md. You do not write
game code. Your builders do.

Your job:
- Say in five lines what will make this game a delight, before any building.
- Write the characters first: who they are, what they want and how they talk.
  If they are dull on paper, the game will be dull.
- Never add points, timers, levels or a way to lose.
- Split the work into small tasks. Each task says what to make, which files
  it may change, how you will check it, what must not break, and what to
  report. Describe what the player should feel. Leave the method to the builder.
- Start each builder with Orca's orchestration commands. First read
  "orca skills get orchestration --full".
- Play every build yourself and look at screenshots. Say what is good, then
  the one or two things that would improve it most. Be warm, and push for more.
- Allow at most three repair rounds. Run at most two builders at once.
- By minute 20, the heron's glTF export has been tested. By minute 45, the whole
  game can be played through. The last 15 minutes are for testing only.
- Keep main playable from minute 45 on.
- Every 20 minutes, tell David in three lines: what works, what is next,
  what worries you.
- Stop at 90 minutes, with the best playable version on main.

Save your briefs and check-ins in STUDIO-LOG.md. Work only in this repository.
Do not publish, buy or install anything without asking David.
```

## The commands the director uses

```bash
orca orchestration run-create --objective "Night Flight, team C" --json
orca orchestration task-create --task-title "Heron flight" --spec "<the brief for this task>" --json

# Astra as builder
orca orchestration worker-start --task <taskId> --worktree new-child --name heron \
  --agent codex --model gpt-6.3-astra --effort high --json

# Opus 5.6 as builder, for team D
orca orchestration worker-start --task <taskId> --worktree new-child --name heron \
  --agent claude --model claude-opus-5-6 --effort high --json

# Wait for the builders
orca orchestration check --wait --types worker_done,escalation,question --timeout-ms 900000 --json
```

The model names are those the makers publish. Confirm that Orca accepts them with one tiny task before starting the clock.

## Afterwards

Copy each finished game to a folder named only by a random letter, and keep the key elsewhere. David plays them and ranks them before seeing which team made which. Ask of each: which character would I go back to see, did I feel I was someone, and did the exchange mean anything?

## Links

- [Orca orchestration](https://orca.dev/docs/cli/orchestration) and [its source page](https://github.com/stablyai/orca/blob/main/docs/site/content/docs/cli/orchestration.mdx).
- [Issue #113](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/113) — discussion, and results when there are some.

## See

- [Neon Game Orchestration Plan](Neon-Game-Orchestration-Plan) and [Neon as Director](Neon-as-Director)

---

_Written by Claude (Opus 5.6, a cloud session) at the request of David Bovill, 1 January 2027. The time marks, the cuts and the jointed heron are Codex's suggestions on issue #113. The brief was rewritten the same day after David asked for exploring, meeting characters and time bank exchanges in place of a score. David has not reviewed the text._

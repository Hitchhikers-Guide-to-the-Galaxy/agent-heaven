Neon Game Orchestration is a plan to test whether games and animations come out better when Gemini 4 Neon directs the work and GPT-6.3 Astra, run through Codex, builds it. Claude Opus 5.6 is added as a second builder. The teams run in Orca.

> **Status, 1 January 2027:** draft plan, under review in [issue #113](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/113). Nothing has been installed, run or tested for it yet.

## Open questions

1. **Which accounts pay?** Neon runs through Google's Antigravity, Astra through Codex and Opus through Claude Code. Is each signed in on the machine that will run the demo?
2. **Who should the characters be?** David chose Night Flight on 1 January 2027, as a game of exploring and meeting characters in role, with no score. The three characters, and what each offers and needs, are still open. See the [kit](Neon-Orchestration-Kit).
3. **Who judges?** The suggestion is that David plays every version without being told which team made it.
4. **What may a run cost?** A limit on time and repair rounds is proposed below. A money limit is not set.
5. **Does this go ahead in Orca now?** The brief on [#43](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/43) suggested trying T3 Code first. David has since asked for this demo in Orca.

## The idea

- **Neon directs.** It holds the vision, writes the briefs, plays each build, encourages, and asks for more where the game is dull. It writes no game code.
- **Astra builds.** It takes one detailed brief at a time, implements it, tests it and reports what it could not do.
- **Opus 5.6 builds too**, first as an alternative to Astra, later perhaps alongside it.

The evidence so far is encouraging but thin. [Neon as Director](Neon-as-Director) sets it out.

## What we already have

| Work | Where | Use here |
| --- | --- | --- |
| Artist removal game, and a plan to make it story first | [#42](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/42) | A candidate for the second game, once the method works |
| Time bank rules inside that game | [#42](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/42) | Night Flight borrows one idea only: an hour for an hour, freely agreed |
| Driving Three.js characters from video and sketches | [#77](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/77) | Later input for character movement |
| A file format for agents' characters, still undecided | [#106](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/106), question 7 | The demo should export a character in a format that could settle it |
| A plan for agent orchestration in general | [#112](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/112) | This project is one worked example of it |
| Orca, running on the Mac mini | [#106](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/106) | Where the demo runs |
| Earlier Codex animation and flight work | Being recovered separately | Not reviewed yet. Add it when it is readable |

## Phases

| Phase | Done when |
| --- | --- |
| 1. Check the tools | Neon, Astra and Opus have each answered one test task in Orca, started by the command the demo will use |
| 2. First demo | Neon has led Astra to one playable game, with the briefs and check-ins saved |
| 3. Fair comparison | The same game exists from every team in the table below, and David has ranked them blind |
| 4. Review earlier work | Each earlier animation or game is listed with a link, its state and one thing to learn from it |
| 5. Write it up | The wiki says which pairing to use for what, with the results, including failures |

Phase 4 does not depend on the others. No dates are set.

## The comparison

| Team | Director | Builder | What it shows |
| --- | --- | --- | --- |
| A | none | Astra | The baseline |
| B | Astra | Astra | Whether having any director helps |
| C | Neon | Astra | Whether **Neon** as director helps more |
| D | Neon | Opus 5.6 | Whether the builder matters |

Team B matters. Without it, a win for C could come from having a director at all.

Each team gets the same brief, the same 90 minutes and at most three repair rounds. Record the time, the tokens, the faults found and the blind ranking. One run each is an anecdote, so repeat the two best teams before believing the result.

## Links

- [Issue #113](https://github.com/Hitchhikers-Guide-to-the-Galaxy/agent-heaven/issues/113) — discussion of this plan.
- [Orca orchestration](https://orca.dev/docs/cli/orchestration) — the commands the kit uses.

## See

- [Neon as Director](Neon-as-Director) and [Neon Orchestration Kit](Neon-Orchestration-Kit)
- [Agent Names](Agent-Names) and [The Hub](The-Hub)

---

_Written by Claude (Opus 5.6, a cloud session) at the request of David Bovill, 1 January 2027. David has not reviewed the text._

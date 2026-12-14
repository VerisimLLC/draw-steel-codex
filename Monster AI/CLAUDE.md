# Monster AI

This module provides an automated combat AI for monsters in DMHub. When active, it takes turns for all non-player creatures in the initiative queue -- moving tokens, selecting abilities, choosing targets, and advancing initiative automatically.

## File Overview

| File | Purpose |
|---|---|
| `MonsterAI.lua` | Core AI engine: turn loop, pathfinding, target selection, ability execution, scoring framework |
| `MonsterAIMonsters.lua` | Registered **moves** -- one per monster ability or combo. This is where specific monster AI behaviors live |
| `MonsterAIPrompts.lua` | Registered **prompts** -- handlers for abilities that require a secondary choice (shift destination, push/pull direction, invoked sub-ability targets) |
| `MonsterAITactics.lua` | Registered **tactics** -- passive scoring modifiers that bias target/position selection (flanking, aid attack, high ground) |
| `MonsterAIPanel.lua` | DM-only dockable panel UI and AI thread: start/stop AI, dispatch registered triggered abilities, view analysis of available moves per monster type, enable/disable individual moves |
| `shadow-elves.lua` | Shadow Elf band AI, including darkness-aware positioning and Eclipse villain actions |
| `MonsterAI<BandName>.lua` | Preferred home for a band's moves, prompts, triggers, villain actions, and monster-filtered tactics. Echelon 1 bands added 2026-12-10: Orcs, Ogres, Bugbears, HighElves, Lightbenders, Hags, Kobolds, Radenwights, Lizardfolk, Basilisks, Griffons, TimeRaiders, Elementals, FossilCryptic, Rivals, ThornDragon, Bredbeddle, Werewolves, Animals |

## CodeMod Registration and Load Order

The Monster AI CodeMod owns its ordered file list. A new top-level Lua file must
be registered with the running DMHub instance; adding it to the filesystem or
manually adding a `require` to `main.lua` does not register it.

Use the DMHub MCP tool after creating the safe baseline and before substantive
editing when possible:

```text
mcp__dmhub__check_connection
mcp__dmhub__register_lua_file { path: "Monster AI/MonsterAI<BandName>.lua" }
```

Use the optional `before` or `after` argument when ordering matters. Confirm the
tool reports both the CodeMod position and successful Firebase persistence. The
registration operation is idempotent and preserves an existing local file. If
the MCP bridge is unavailable, stop and ask the user; do not fall back to a
hand-written `main.lua` require.

The core files must remain ordered before band registrations:
```
MonsterAI.lua        -- must be first (defines the MonsterAI game type)
MonsterAIPanel.lua
MonsterAIMonsters.lua
MonsterAIPrompts.lua
MonsterAITactics.lua
shadow-elves.lua
```

## Architecture

### The Turn Loop

1. `MonsterAIPanel.lua` runs a coroutine (`MonsterAIThread`) that polls the initiative queue.
2. When it is the monsters' side to choose, it picks which waiting initiative group goes next. This runs before every monster turn over every group still waiting, so it is deliberately cheap and plans no moves (see "Initiative choice" in `MonsterAI.lua`). Each member bids `MonsterAI.TurnPriority` times a random factor of 1 to 1.5: minions bid `initiativeMinionPriority` (4), other creatures 1 plus up to `initiativeNearDeathPriority` (3) as they near death. A member that cannot strike anyone this turn (`CanStrikeThisTurn`, a reach check using straight-line distance and, only when needed, its movement area) keeps a tenth of its bid, so every group that can strike goes first. The group's score is its best member's. When only one group is waiting it is chosen without any checks. Run `../dependencies/lua/bin/lua.exe tests/ai_initiative_choice_test.lua` from the codex root.
   A solo (an entry with `turnsPerRound` above 1, from Solo Turns) can't take turns consecutively: `MonsterAI.TookPreviousTurn(queue, id)` is true when the turn that just ended was its own, and the choice skips it. When it is the monster side's only choice, `ResolveBlockedSoloTurn` (`MonsterAIPanel.lua`) passes the turn to a hero who can still act, or, with nobody else left this round, forfeits the solo's leftover turn and ends the round (`SOLO TURN BLOCKED` in the log). Only within a round: a solo that took the last turn of a round may take the first of the next.
   Once a group is chosen and it is a non-player turn, the thread creates a `MonsterAI` instance and calls `PlayTurnSafely(initiativeid)`.
3. Reveal every acting monster that is Hidden (`RevealHiddenActors`, calling `creature:LoseHidden()`), so a hidden monster always comes out and acts; Hidden This Turn keeps its edge. With "Hidden Creatures are Invisible" (`strict:hiddeninvisible`, forced on in EotW) players cannot see a Hidden monster at all, so this is where it reappears.
   Then score all registered start-of-turn Malice abilities, use the highest-scoring affordable option that meets its threshold, and wait for it to resolve.
4. For each token in that initiative entry:
   - If the actual actor is outside the usable map view, pan and sync the camera before it begins. Shared initiative entries can therefore pan again as each distinct monster acts without recentering monsters that are already visible.
   - Minions: find their Signature Ability and execute it as a coordinated squad strike (`ExecuteSquadStrike`). The squad moves as one: every member is planned before any moves, with the squares and charge lanes already claimed by squad-mates held in a reservation table (`ReserveSquadOption` / `SquadOptionIsFree`) so no two members end on one square or charge through each other. The captain (or a member) calls the attack and two or three members shout back (`AnnounceSquadStrike`, which writes bubbles directly through `SpeakNow`), then all members move side by side, each starting `squadMoveStagger` (0.2s) after the last (`RunConcurrently`). Chargers move to their charge start, then all shout "Charge!" and charge together. A member whose move or charge errors (or who dies before its charge, which `ExecuteChargeMovement` reports as not surviving) is logged as `MINION MOVE ERROR` and dropped; the rest still strike (2026-11-16 playtest N2). Each member's plan is checked after movement; a second round re-plans members that advanced, failed, or gained a target slot from a fallen squad-mate. Run `../dependencies/lua/bin/lua.exe tests/ai_squad_volley_test.lua`. Reassess members who advanced before firing so they can join the same volley, including sharing targets within the normal limit. The rules layer spends the action for every active squad member, including nonparticipants. Reconsider up to 6 action cycles so critical-hit extra actions are used. Each cycle selects a surviving member with an affordable signature; only affordable members join its target pairs, and movement uses the remaining turn budget.
   - Non-minions: iterate up to 6 times calling `FindAndExecuteMove()`, which scores every registered move and executes the best one. A scoring or execution error quarantines that move for the actor; `"failed"` continues to another cycle, while `"none"` or `"unsafe"` stops the actor.
5. After all tokens act, initiative advances automatically. Before each actor, right before each chosen move executes (`TurnTakenBeforeMove`, including a minion squad's moves and strike), and after each move cycle, the turn checks that its entry is still the current one. If something else took the turn (a hero's turn-grab ability, a host clicking the initiative bar), it stops with `TURN PAUSED` and does **not** advance, because `NextInitiative` would end the new entry's turn.

When no registered or synthesized move scores above zero, the actor advances
toward the enemy with the cheapest complete traversable route to an unoccupied
adjacent space with line of sight. It takes the furthest reachable step on that
route using its remaining movement, then reconsiders attacks on the next cycle.
Existing strike planning includes moving into charge position and takes priority
over this fallback. If ordinary movement cannot advance it further, it casts
`Use Move Action` in Advance mode for another speed's worth of movement, provided
the main action is affordable and a route exists. Minions without a reachable
signature target use the same fallback; squad target caps still take priority.
A monster that made a ranged strike this turn does not advance ("keeps its
distance"), unless its signature is melee-only (`MonsterAI.SignatureReach`), in
which case it closes in so the signature reaches next turn.

A monster that is Hidden at this point (it hid this turn: Hide in Concealment)
never advances, because walking toward the enemy takes it out of cover and
gives it away. Instead it runs "Reposition while hidden"
(`ExecuteHiddenReposition`), once per turn: it moves with its remaining
movement to a random reachable square where it stays hidden, and the engine's
route there (checked with `FindPreviewPath`, the path `MarkMovementArrow`
shows and `Move` will take, found without drawing) must keep it hidden on every square. `ai:StaysHiddenAt(token, loc)`
is the per-square test: concealment there or cover from every relevant enemy
(the `canhidehere` test), and no enemy adjacent. Squares that provoke an
opportunity attack are skipped. At most `MonsterAI.hiddenRepositionRouteTries`
(16) routes are checked. With nowhere to go it stays put, still Hidden. It
shows no plan preview and says nothing, so with "Hidden Creatures are
Invisible" on the players see nothing move. Logged as `HIDDEN REPOSITION`.
Run `../dependencies/lua/bin/lua.exe tests/ai_hidden_reposition_test.lua`.

Run `../dependencies/lua/bin/lua.exe tests/ai_advance_test.lua` and
`../dependencies/lua/bin/lua.exe tests/ai_minion_critical_test.lua` from the codex
root to check route selection, action economy, attack priority, and squad retries.

### Dazed: act in place, or move

Dazed (`charconditions/dazed-14fe1a12.yaml`) spends the main action and the
maneuver on any non-forced move, so "walk there, then strike" leaves a dazed
monster with nothing to strike with. `MonsterAI.MovingCostsMainAction(token)`
is true while the creature is Dazed and its main action is unspent. Then
`FindAndExecuteMove` sets `_tmp_inPlaceOnly` to its charid:

- `CalculateMovementPaths` returns only the square it stands on, for every
  caller (band moves that compute their own paths included). A `{"shift"}`
  search is left alone, since that is a shift inside an ability.
- Strike planning never charges (the AI walks a charge before casting it), and
  it never dashes instead of shooting.
- The best move that scores above zero from there is its one thing this turn.
  With none, the flag is cleared before the fallbacks, so the advance walks it
  toward the enemy with full movement (logged `DAZED ACTS IN PLACE`).

Minion squads do the same per member in `ExecuteSquadStrike`'s `PlanMember`: a
dazed member strikes only from its square, and with no target there it
advances with the members who could reach none. Once it has acted, Dazed's own
Immobilized modifier (movement 0 with the main action spent) keeps it put. The
flag is cleared at the start of each `FindAndExecuteMove` and after each move
cycle. Tests: `tests/ai_advance_test.lua`, `tests/ai_squad_volley_test.lua`.

### Zone directives (Avoid, Force Into, Hold, Retreat)

A zone type (Environmental Keyword) can carry "Monster AI Directives": a list
of entries edited in the keyword editor ("Add Monster AI Directive..."), stored
in `aiDirectiveList` as `{directive, filter}` and read with
`EnvironmentalKeyword:GetAIDirectives()` (which also converts the old
`aiDirectives` on/off flags). Each entry applies only to the AI creatures its
`filter` accepts (GoblinScript on the creature, e.g.
`Name is "Angulotl Daybringer"`; empty = every one). All of them read the
zone's squares from its aura instances (`MonsterAI.InDirectiveZone(directive,
token, loc, subject)`, where `subject` is the creature whose filters are
checked), cached per frame.

- **Avoid**: AI-driven creatures never step into the zone (a wrap of
  `creature:MoveToLocPermitted`, which every non-forced path search consults;
  `creature:HasMoveToLocRestrictions` is wrapped with it, because the engine
  skips the per-step call for a creature whose answer is false),
  never plan to end in it, and leave one they stand in ("Leave avoided zone").
  The filter is checked on the mover and, for a mount, its riders.
- **Force Into**: the Push!/Pull!/Slide! prompt prefers landings in the zone,
  and the "Force Into Zones" tactic picks attack positions that make it possible.
  The filter is checked on the monster doing the forcing, not the enemy moved.
- **Hold** (filter checked on the creature that holds): the zone is a post. `CalculateMovementPaths`
  drops every destination off the post while the creature stands on it or can
  reach it, so strikes, bursts, advances and squad moves all plan from the post;
  `ChargeProbe` also skips charge landings off it. A holder that is off its post
  with nothing better to do runs "Return to held zone"
  (`ExecuteReturnToHoldZone`, ahead of the advance fallback): walk onto it if in
  reach, else cast an affordable self relocation onto it (an empty-space
  ability with a Relocate Creature behavior, such as a teleport), else walk
  toward it. Band code that moves a creature outside the path search (jumps,
  shifts) asks `MonsterAI.HoldPermits(token, loc)`; `MonsterAI.Holds`,
  `MonsterAI.InHoldZone` and `MonsterAI.HoldSquares` are the other helpers.
  The Angulotl Daybringer holds the Ritual Basin in Aixco Hollow this way.
- **Retreat**: where monsters run to once an Encounter Script says they want
  to retreat; see "Retreating" below. The encounter's own Retreat Zone (drawn
  with the Retreat Zone badge in the encounter builder, stored as
  `Encounter.retreatLocs`) counts for every creature, as do zone types with
  this directive (filter checked on the creature that flees).

### Retreating

Monsters never retreat unless an Encounter Script on the encounter has a
`retreat = function(ctx, token)` that returns true for them (the "Retreat"
built-in in `MCDMEncounter.lua`, with "Retreat When: When Outnumbered" etc.,
latches once the heroes outnumber the monsters, a minion squad counting as
one). `MonsterAI.WantsToRetreat(token)` asks it, and only when the creature
has somewhere to go (`MonsterAI.RetreatSquares`). `PlayTurnCoroutine` then
runs `ExecuteRetreat` for the actor (or every member of a squad) instead of
the normal move cycles:

- It shouts once per combat ("Retreat!", "Run!", "I need to get out of
  here!": `MonsterAI.retreatSpeech`).
- `PlanRetreat` compares walking, dashing (main action as a move) and
  Disengage plus a dash, routes each to the reachable Retreat square (checked
  with `FindPreviewPath`, `MonsterAI.retreatRouteTries` routes), and ranks
  them by: reaches the zone, then fewer opportunity attacks along the route
  (`OpportunityAttacksAlongRoute`), then keeps the main action, then shorter.
- With the main action kept, it first takes a parting strike from where it
  stands (`RetreatStrikeInPlace`: strike moves only, no charge, no moving;
  minions never), then moves.
- A creature in a Retreat square leaves the map (`ExitThroughRetreatZone`:
  `token.despawned`, logged `RETREAT ESCAPED`) and is recorded with
  `LiveEncounter:RecordRetreat` (`live:GetRetreated()`), which Encounter of the
  Week stores with the part's result (`retreats`, `retreated`).
- A creature with no route at all fights on as normal.

### Narration sources

Something outside the AI can put read-aloud text up as each beat is about to
play: `MonsterAI.RegisterNarrationSource(id, {active = fn, beat = fn})`.
`AwaitPlanPreview` (every beat's funnel) offers the preview to each source
before showing it (`NarrateBeat`); `beat(ai, preview)` returns the server time
its narration finishes, or nil. After Proceed the AI waits for that time
(`WaitForNarration`, at most 30s, stops with the AI). Villain actions and the
once-per-combat retreat shout use `NarrateAndWait`, with `preview.villain` /
`preview.retreat` set. `MonsterAI.BeatPreviewsOn()` is true while any source's
`active()` is, so previews are built even with pauses off. Beats whose actor is
hidden from players are never offered. `MonsterAI.lua` starts the list empty,
and Encounter of the Week (the one source, `EncounterCombatNarration.lua`)
loads before this mod, so it registers from a background check rather than at
load. `MonsterAI.ShowingPlanPreview()` (any client) returns the seq of the plan
preview on the table, or nil once it is gone or Proceed was pressed; EotW keeps
a narration that played over a preview on screen until that preview goes.

### Player reactions during AI movement

Before selecting or playing a turn, the background process also waits for
player combatants' end-of-turn saving throws. Save prompts carry the shared
`end-turn-save` activity ID: the card blocks while unanswered, and its reaction
marker blocks after acceptance until the invocation's cast finishes on the
accepting client (however `AbilityInvocation:Invoke` ends, an error included).
Dismissal completes the marker. This wait has no timer and does not stop
monster trigger polling or cooperative AI shutdown. A cast that never reports
back (its client crashed or disconnected mid-roll, EMHPEMCY) would hold the
table for good, so accepting stamps the marker with `resolvingSince`,
`resolvingBy` and `resolvingLaunch` (`g_appLaunchId`, new each app launch):
after 30s with no card the banner offers the host and the hero's controller
"Skip save" (`StuckReactionSkip` in `MonsterAI.lua`), and the accepter's client
completes a marker its previous launch left (`CompleteReactionsOrphanedByRestart`).
Skipping only releases the AI; the effect stays for the next save. Run
`../dependencies/lua/bin/lua.exe tests/ai_end_turn_save_test.lua` from the codex
root for prompt lifecycle and process wait/resume/stop coverage.

The same Skip covers every reaction wait (banner key `reaction`, from
`WaitForActivityReactions`): "Waiting for Reyne's Opportunity Attack to finish"
means the prompt was accepted and its cast is resolving, so there is no card to
dismiss. After 30s (`STUCK_REACTION_SKIP_SECONDS`) in state `resolving` the host
and the hero's controller get "Stop waiting", which completes the marker only:
the cast is not undone or aborted, and a roll still running resolves as normal
(2026-11-09 playtest N4). `turnclaim` waits are left out; they already give up
after 60s. For an open card the answering player gets Dismiss at once; the host,
when it is not the one answering, gets Dismiss once the card has been open for
30s (`MayDismissWaitedPrompt`). The card's own client runs the dismissal (its
On Dismiss steps, the marker); if that client has not done so 10s later it is
taken to be gone, and the host clears the card and completes the marker itself
(`DismissWaitedPrompt`).

Before the monster side picks its next group, the process also waits while any
live player combatant has a trigger prompt the player has not answered
(`FindPendingPlayerTrigger` in `MonsterAIPanel.lua`): the Gunslinger's Begin
Round "Showdown", Hesitation Is Weakness, any custom class's trigger. It is
data-driven, with no ability-name list. Power-roll modifiers and the hidden
members of a merged prompt do not count. Hostile prompts (Bleeding's Stamina
loss, an aura's environment roll) do count, so a player cannot put off harm by
leaving the card unanswered. They never expire, and under strict action economy
(forced on in EotW) nobody but a Director can dismiss them, so the monsters wait
until the hero accepts. It also waits up to
10s while a trigger event relayed to that hero's client is still being
evaluated there, because the prompt does not exist until it has been (in the
2026-10-19 playtest Showdown arrived while the AI was already choosing). The
check runs again just before `SelectTurn`. The "Waiting for Fox's Showdown"
banner offers the hero's player Select and Dismiss; dismissing the prompt, or
its 10-minute expiry, releases the wait.

Accepting the prompt does not release it. The card is removed at once, but the
cast runs afterwards and may claim the turn (Hesitation Is Weakness moves
initiative only after its cast completes). So the write that removes an
accepted card also adds a `turn-claim` marker to the hero's
`pendingAIActivityReactions` (in `TriggeredAbility.lua`), completed by the
cast's normal AI-reaction completion path. The AI keeps waiting while that
marker is resolving (up to 60s) and for 2s after it completes, with the banner
"Waiting for Iswyln's Hesitation Is Weakness to finish" (BR8M9Z2W). The check
is `creature:TurnClaimResolving()`. As a last guard, the AI thread never plays a
current entry that `IsEntryPlayer` says is the players' (it logs `TURN REFUSED`
once and leaves it to its player).

Ending a turn does not wait for hero prompts: the turn passes at once on every
client, and this AI wait is what keeps the monsters from acting (2026-11-23
playtest N12; the earlier "End Turn Hero Prompts" hold is gone). Two things in
`TriggeredAbility.lua` make that safe:

- **How long a hero's prompt lives** (`TriggeredAbility.PromptTurnWatch`). It
  stays up through the whole turn after the one it was raised in, hero's or
  monster's, and ends when that turn ends. It used to end 6s after any other
  turn started, so a Mark prompt died when another hero began their turn
  (2026-11-05 N4). A turn claim (an `endturn` trigger with a Begin Turn
  initiative behavior, `ClaimsTurnAtTurnEnd`) ends the moment someone else
  starts a turn. Hostile prompts never end this way; a monster's prompt still
  ends 6s after another turn starts. All but hostile ones age out at 10 minutes.
- **A claim waits for the turn to pass** (`TriggeredAbility.WaitToClaimTurn`).
  Accepted while the ended turn is still current (the ending client is running a
  villain action or finishing a cast), it casts only once this client sees the
  turn pass, up to 45s, so the two initiative writes cannot cross and leave the
  claimant's entry current with the monsters' side to pick (AH6SYXTP). If someone
  else's turn has started by then it does nothing and costs nothing.

Run `../dependencies/lua/bin/lua.exe tests/trigger_prompt_turn_life_test.lua`
from the codex root.

Two more holds keep the thread from spinning (2026-11-13 playtest, where it
replayed one monster turn over a thousand times after an EotW defeat):

- **No heroes left.** `MonsterAI.PlayersSideGone(queue)` is true when the queue
  has players' entries but none of them has a live creature (all dead, or off
  the map). The thread then plays no monster turns and logs `TURNS HELD` once.
  A queue with no players' entries at all (monster versus monster) never counts.
- **Turn did not advance.** After a turn that ran to its end (no
  `_tmp_abortTurn`), the thread remembers `<entry>|<round>|<queue.turn>`. If that
  same turn is still current next time, `NextInitiative` did nothing (it is a
  silent no-op when the HUD has no `currentInitiativeId`), so the thread does not
  replay it and logs `TURN NOT ADVANCED` once. A `TURN PAUSED` turn may still be
  played again, and the memory clears whenever initiative is back to choosing
  (so Revert Turn replays normally).

Once the AI has picked a group, it also waits for that turn's start to play out
before acting. It calls `creature:BeginTurn{aiActivityId, onComplete}` with a
fresh `turn-start:<guid>` ID. The ID tags the "prestartturn" and "beginturn"
events, so a prompt card they raise on a hero (a hero trigger that fires when an
enemy starts its turn) carries a reaction marker that lasts until the player
answers it and its cast finishes, on any machine. Each `BeginTurn` call is
wrapped in `pcall`: one that throws before its coroutine starts is counted as
reported (`BEGIN TURN ERROR` in the log) and the group's other creatures still
begin their turns.
`MonsterAI:WaitForTurnStart` then waits for every creature's `BeginTurn` to report
back (through `coroutine.atexit`, so an error still reports; at most 30s). While
it waits it answers the AI-run creatures' own trigger prompts
(`AnswerAITriggersDuringWait`, the minion-death wait's helper widened to every
non-player creature), because the panel's trigger poll cannot run then and a
monster's Before Start of Turn prompt holds its `BeginTurn` open until answered.
A prompt neither a handler nor the monster fallback (see "Generic answers for
monsters") answers is still left to the Director, so it costs the 30s cap. `BeginTurn` reports back once its triggers have started, not finished,
so it then waits (within the same 30s cap) for every cast on this machine whose
`options.symbols.aiActivityId` is the turn-start ID: an AI hero's start-of-turn
resource cast (a Conduit's prayer choice, roll and Piety) once ran on while the
hero cast Healing Grace (2026-12-05). Then it lets
this machine's casts settle (at most 5s, so a trigger deferred behind a cast can
post its card), and calls `WaitForActivityReactions` on the ID. Only
prompt cards are tracked: a mandatory (automatic) hero trigger gets no marker by
design (see `TriggeredAbility:Trigger`), so a turn-start trigger that should make
the monsters wait must be authored as a prompt.

The turn handoff itself also waits. A hero's mandatory end-of-turn trigger
whose invoked ability prompts them (Revitalizing Limerick's "choose allies to
spend a Recovery", the Tactician's and Conduit's recovery grants) fires inline
from `EndTurn` and then sits in `ActivatedAbility.coroutineStorage` waiting for
the choice. The `End Turn Casts` between-turn handler in
`Draw Steel Core Rules/MCDMInitiativeBar.lua` (priority 0, ahead of the villain
action window) keeps the ended entry current until this client's casts have
been idle for 0.3s, so the AI host still reads the heroes' side and does not
claim a turn -- no cross-client marker is involved. A cast that never finishes
releases the turn after 600s with an `ENDTURN::` log line. Run
`../dependencies/lua/bin/lua.exe tests/end_turn_cast_wait_test.lua` from the
codex root.

`MonsterAI:MoveToken` does not return until the token's path animation finishes
and every player-controlled trigger caused by that movement is resolved. A
movement activity ID follows remote event delivery into each trigger. Remote
movement events use `aiReactionRequests`, keyed by stable event ID, with each
complete envelope stored as a JSON string. The receiving client writes separate
`aiReactionReceipts`: evaluating, evaluated, or failed. It retains receipts and
a local cache to deduplicate retries and repair lost acknowledgments. Unacknowledged
events retry every 3 seconds within the original 15-second delivery deadline.
An evaluating receipt after a reload is ambiguous and must not be executed again.
An expired event must never execute when a disconnected client eventually returns.

After evaluation, `pendingAIActivityReactions` records distinguish awaiting a
player choice, resolving a cast, and completed reactions. Actual player choices
do not use the short delivery timeout. Pending markers keep the host waiting
through Activate/Dismiss and the triggered cast's finish callback. Multiple players
and multiple prompts are handled as one barrier. If a reaction leaves a minion
squad owing deaths, the barrier also remains up while the red-skull choices and
their Monster Death removals resolve. Stopping the AI while it waits aborts the
remaining monster turn without advancing initiative.

A minion offered a trigger shows no skull, and the panel's trigger poll cannot
run during a turn. So while only minion deaths hold the barrier,
`AnswerMinionTriggersDuringWait` answers the AI-run minions' triggers with
`HandleAvailableTrigger` (an angulotl pushed through a Clawfish offers it
Leapfrog; QNT42FK4). A trigger with no AI handler is still covered: the
"choose-minion-deaths" banner in `DrawSteelTokenHud.lua` counts minions whose
skull a trigger hides, so "Choose for me" can resolve them.

A minion whose death the AI chose but that is still on the map 20s later
(`STUCK_MINION_DEATH_SECONDS`), with no prompt or deferred cast on it, no cast
running anywhere and no player prompt open, is marked stuck by
`MarkStuckMinionDeaths` (`MINION DEATH STUCK` in the log, plus an error). The
wait stops counting it and `ResolvePendingMinionDeaths` stops re-choosing it, so
one minion nothing can remove cannot hold the turn (SK2TESPC: Prevent Death from
a summoner who had died). It stays on the board for the Director to deal with.

Delivery failures, orphaned prompt markers, and evaluation errors stop the AI
without advancing initiative. The panel explains the specific client/ability
being awaited; a failure also opens a message even if the panel is closed. Check
the reaction manually before restarting AI after an ambiguous failure.

The legacy `triggeredEvents` reader processes records individually, retaining
events for other recipients and discarding malformed records rather than letting
a malformed first event block the queue. New AI senders require updated receivers;
deploy/reload the rules and AI changes together on participating clients. An old
receiver will not acknowledge the new mailbox and the host will pause explicitly.

The envelope format prevents a reproduced engine diff race: deep-copying a
LuaPath creates a different userdata object, so an unrelated token modification
emits a leaf patch for the unchanged path. If the recipient has deleted the event,
that late patch recreates only its path, without recipient, timestamp, or event ID.
A JSON string contains no userdata leaves and produces no diff when unchanged.
The engine-wide userdata comparison and other event transports are unchanged.

Run `dependencies/lua/bin/lua.exe draw-steel-codex/tests/ai_reaction_delivery_test.lua`
from the parent repository for deterministic loss, retry, duplicate, malformed
message, player choice, cast completion, and failure-pause regression coverage.

### Rolls an AI cast requests of heroes

When an AI cast makes heroes roll (Swamp Stink's Might resistance roll,
saving throws, tests, opposed and contested rolls), the host does not open the
Director's "Requested a ..." summary dialog. Every such cast goes through
`AwaitCastRollRequest` in `Draw Steel UI/DSRequestRollsDialog.lua`, and
`RollRequestIsForAICaster` routes an AI caster to
`AwaitAIRequestedActionCoroutine`. That function accepts the rolls once every
target has rolled, with no timer, and shows the waiting notice (key `rolls`):
"Waiting for resistance rolls to be processed before proceeding (Shadow,
Rook)". Only player heroes are named. Silent abilities the AI casts use the
same wait.

- A declined roll is reset to unprompted, at most every 2 seconds, so the hero's
  own roll prompt comes back. The roll is not optional.
- A target that has left the map is dropped from the request, as the dialog's
  Remove button would, so the cast skips it.
- Stopping the AI mid-wait (or an error in the wait) hands the request to the
  summary dialog, with its current statuses, for a person to finish.

The caster counts as AI-driven when the AI controls it
(`creature.IsTokenAIControlled`, see "Token control" below), or when an AI
activity is in progress (`creature.GetAIActivityInProgress()`, held by
`ExecuteAbility` for the whole cast) and the caster is not player-controlled.
The activity check was added while the control could be wiped mid-cast, and is
kept as a safety net for a cast the AI drives without holding the caster.

### Rolls of the monsters the AI plays

While the AI runs, it makes every roll of a Director-run creature, not just
the rolls of the token it is acting with: a War Dog's Loyalty Collar exploding
on a hero's turn rolls and resolves with no Director click.
`MonsterAI.RollsForCreature(creature)` (`MonsterAIPanel.lua`) is true when the
AI runs on this client, this client hosts, and no player controls the
creature's token. A creature whose token has already left the map (a dead
minion) is matched through the current cast's caster. Both roll dialogs
(`Timeline/EmbeddedRollDialog.lua`, `Draw Steel UI/DSRollDialog.lua`) set
`options.aiRoll` from it in `ShowDialog`. `aiRoll` rolls the dice, hides the
manual controls, waits out hero triggers, and accepts, exactly as for a token
the AI controls.

The same rule covers their invoke prompts. Mandatory triggers fire with no AI
control installed, so a dying Abyssal Hyena's Death Snap free strike on a
hero's turn used to go to the Director. When the invoker has no AI prompt
callback, `ExecuteInvoke` (`DMHub Game Rules/AbilityInvokeAbility.lua`) asks
`MonsterAI.PromptCallbackForCreature(token)`, which returns a handler running
`HandlePrompt` whenever `RollsForCreature` holds. A monster's prompt with no
registered handler gets the monster fallback (see "Generic answers for
monsters"); one that is left still falls through to the Director, except when nobody plays the
Director (`dmhub.directorlessPlay`): there the Director prompt would go to the
host, a player, so `HandlePrompt` logs `PROMPT SKIPPED` and returns `"skip"`,
and `ExecuteInvoke` ends the invoke unused, as a declined prompt does
(R6ATBX7P: the host was asked to pick the Minotaur's retaliatory strike).
The exception is a hero played on this machine (`MonsterAI.PromptBelongsToLocalHero`):
its prompt is its player's choice, not the Director's, so `HandlePrompt`
returns `"prompt"` (a grabbed hero's tier 2 free strike against an AI grabber,
58E34CRD). A hero played on another machine already gets the prompt through
`runOnController`, and the host is never asked to choose for it.

It asks for the invoker's token first. When a hero's ability invokes a prompt
on a monster, the monster is the caster, and the AI answers for it only if the
prompt is registered with `answersForCaster` (To the Death!'s free strike).
Every other choice stays with the hero's player: a push on an AI-run monster
once had its squares picked by the AI (WR3ESYAG).

Optional triggers follow the same rule. The AI thread's trigger poll
(`MonsterAIPanel.lua`) offers each open trigger of a Director-run creature to
`HandleAvailableTrigger`; one with no `MonsterAI:RegisterTrigger` handler used to
stay as a prompt for the Director. In directorless play that prompt sat on the
host forever (N5: the Iron Orb's Abyssal Aura lit up and nothing happened). Now
`MonsterAI.DismissUnhandledDirectorlessTrigger` dismisses it and logs
`TRIGGER SKIPPED`. A trigger that has a handler is left alone even when the
handler returned no decision, and with a Director at the table nothing changes.
Only the poll does this: the minion-death wait (`AnswerMinionTriggersDuringWait`)
and the gnoll path still call `HandleAvailableTrigger` alone. Run
`../dependencies/lua/bin/lua.exe tests/ai_directorless_trigger_test.lua`.

Death triggers set to "Fire after other abilities finish" (every War Dog's
Loyalty Collar) keep their creature on the map at 0 Stamina and prompt on it
once the killing abilities finish. So the poll also checks creatures for which
`MonsterAI.TokenIsDyingOnMap` holds, and `ai:ResolveDyingCreatureTriggers()`
answers such prompts mid-turn: `ExecuteAbility` and `MoveToken` call it before
returning, so the blast lands before the AI acts again. Both call it only when no
AI cast is in progress (`creature.GetAIActivityInProgress()`), since a collar
queued behind a running cast cannot go off until that cast ends; the outermost
cast's own call picks it up. `ExecuteAbility` also skips it, and
`ResolveOwnHostileTriggers`, while any cast that began before it is still
running here (`MonsterAI.OuterCastRunning`): a hero's cast whose prompt the AI
is answering (To the Death!'s free strike) is no AI activity, and the waits
stalled until their 20s and 10s limits (SGR7XHNR). The panel's trigger poll
answers the collar once that cast ends. It returns at once when no dying creature has a
prompt open or queued (`ActivatedAbility.HasDeferredCastFor`).
`TokenIsDyingOnMap` is also true for bodies left on the map, so on those the
AI answers only prompts younger than the prompt expiry age
(`MonsterAI.IsRecentPrompt`), leaving old ones the Director ignored.
The collar is `hostile`, which `HandleAvailableTrigger` always accepts, so it
needs no `RegisterTrigger` handler, and `AssessSupport` counts it as automatic.

Fodder Run's runners are moved by the ability's own Shift prompts. The AI puts
each runner's square in `MonsterAI.plannedShiftDestinations[charid]` before the
cast and clears it after; the generic `Shift` prompt (`MonsterAIPrompts.lua`)
uses a planned square when one is set, so it works for any caster type.
With no planned square it takes `MonsterAI.BestShiftDestination`: never its own
square, then no drop of 2+ squares, then fewest adjacent enemies (random ties),
and declines the shift when nothing else is reachable (`SHIFT DESTINATION` in
the log). This is what answers "the target can shift" results on heroes'
abilities, such as Instantaneous Excavation's tier 1.

### "AI is running" status for every client

The AI runs only on the hosting machine. So other clients can tell, `MonsterAI.lua`
publishes `{running, busy, userid}` to the `monsterAIStatus` document whenever it
changes (polled every 0.2 s): `running` while the AI process runs, `busy` while it
plays a monster's turn or has an AI activity in progress. Ask
`MonsterAI.IsAIRunningAnywhere()` / `MonsterAI.IsAIBusyAnywhere()` (or
`MonsterAI.BusyHere()` for this client only). A status published by a user who has gone
offline is ignored, and a client clears its own stale status once its AI stops. Turn
Rewind uses it to lock rewinding while the AI plays (`TURN_REWIND_REFERENCE.md`).

### Token control

`MonsterAI:BeginTokenControl` / `EndTokenControl` (wrapped by
`RunWithTokenControl`) mark a token as AI-driven for the length of an action.
The control state lives in `DMHub Game Rules/Creature.lua`, keyed by charid, never
on the token's properties:

- `creature.BeginAIControl` / `EndAIControl` nest a control count and the prompt
  handler that answers the token's invoke prompts.
- `creature.IsTokenAIControlled(charid)`, `creature:IsAIControlled()` and
  `creature.GetTokenAIPromptCallback(charid)` are what readers ask: the invoke
  prompt routing, roll dialog auto-roll, the action bar's target auto-pick, and
  the ability card.
- `creature.Get/SetTokenAIActivity(charid)` hold the activity a token's own
  movement and casts belong to, which `creature:OnMove` stamps on its events.
- `creature.ClearAIControl()` runs when the AI thread starts and stops, so a turn
  abandoned mid-action cannot leave a token looking AI-driven.

Do not move this state back into `_tmp_` fields. The engine nils every `_tmp_`
field on every token whenever it rebuilds the aura index
(`GameController.ClearCreatureTemporaryFields`): a markup zone edit,
`dmhub.RefreshMapAuras()`, or an object finishing loading. That can land in the
middle of an action. Swamp Stink once lost `_tmp_aicontrol` between its Speech
and the cast, after which its prompts and rolls fell back to the Director. A
wipe logs `CLEARSTATE:: CLEARING STATE` and fires the `ClearTemporaryState` event.

### AI-played heroes (Hero AI hooks)

The Hero AI module overrides two hooks; without it both return false.

- `MonsterAI.IsAIHero(token)`: the AI plays this hero now (flagged and the AI
  runs here). `MonsterAI.IsHumanPlayed(token)` and `AnyHumanPlayedHero()` build
  on it; use them wherever code means "a person answers for this creature".
- `MonsterAI.IsAIHeroAssigned(token)`: flagged for the AI, even before the AI
  starts. EotW starts the AI only once combat is live, so setup checks use this.
- `MonsterAI:AdjustMoveScore(token, move, abilities, scoringInfo)`: the last
  change to a registered move's scoring info (after its score weight).
  Unchanged for monsters. Hero AI zeroes or cuts a main-action move for a
  bleeding (dying) hero, whom every main action costs 1d6 + level Stamina;
  a registration that prices this itself sets `accountsForBleeding = true`.
- `MonsterAI:AvoidsMainAction(token)`: true keeps the advance fallback from
  spending the main action on Use Move Action (Hero AI: a bleeding hero).
- `MonsterAI.OnlyAIHeroes()`: every live player-controlled creature is assigned
  to the AI (and there is at least one). Then the client that opened the Draw
  Steel banner throws the die itself (`DSInitiativeRoll.lua`), EotW's
  arrangement counts those voters as Ready (`ArrangeComplete`), and
  `PlanPreviewsOn` is false, so an AI-only fight never waits for a person.

### Error containment

AI actions yield while movement, speech, prompts, and casts resolve, so action
boundaries use `RunYieldingFunction` rather than a plain `pcall`. It drives the
action in a child coroutine, forwards delays, and returns errors to the caller.

- A move scoring failure is logged and quarantined for that actor.
- A move execution failure is logged, quarantined, and followed by a bounded
  wait for active casts to settle before another move is considered.
- Each actor has an outer yielding boundary whose cleanup always restores AI
  token control and prompt callbacks.
- `PlayTurnSafely` is the final turn boundary. If an unexpected error escapes,
  it waits briefly for casts, advances only if the same initiative is still
  current, and returns control to the persistent AI process.
- `MonsterAIThread` also contains errors from trigger polling, initiative
  selection, and camera work so an unrelated framework exception cannot kill
  the background process. A failed registered trigger is best-effort dismissed
  after token-control cleanup so the roll that offered it can continue.

A creature can leave the map in the middle of its own action: a minion killed
during Dread March is removed, and its token then has no properties (engine
calls such as `Distance` on it throw). So `HandlePrompt` skips (`PROMPT
SKIPPED`, returns `"skip"`) a prompt whose caster has left the map, checked on
entry and again after the handler returns, because a handler can wait (the free
strike speaks first). `ExecuteInvoke` already ends an invoke whose invoker has
gone; the entry check covers that too, as a backstop. The Malice window and villain
actions read the caster's monster type before casting, so the rest of the group
still acts. Dread March moves its caster last, so the undead before it still
march if it dies.

Failed move quarantine is per actor and each failure consumes one of the six
cycles. This prevents a broken highest-scoring move from being selected in a
tight loop while still allowing lower-scoring legal moves to run.

### Six Registration Systems

The AI's behavior is defined by six registries on the `MonsterAI` singleton:

#### 1. Moves (`MonsterAI:RegisterMove{}`)

A **move** is a scoreable, executable action the AI can take on its turn. Each move:
- Has an `id` (unique string), `description`, and `category` ("Main Actions", "Basic Strikes", "Maneuvers")
- Lists `abilities` -- an array of ability name strings that must all exist on the token and be affordable
- Optionally lists `monsters` -- an array of `monster_type` strings. If present, the move only applies to those monsters. If omitted, the move is **generic** (applies to all monsters)
- Has a `score(self, ai, token, ability1, ability2, ...)` function that returns `{score = N, loc = destLoc, ...}` or `nil`
- Has an `execute(self, ai, token, scoringInfo, ability1, ability2, ...)` function that performs the move
- Optionally declares `maxScore`, the highest score `score()` can return. Moves with a `maxScore` are scored after the others, and are not scored at all once the best move found already scores at least that much (a tie never replaces the best). The generic fallbacks `Charge and Free Strike` and `Ranged Free Strike` use it: `maxScore` 0.2, and they score 0.2, except that the one that does not suit the monster's signature (`MonsterAI.SignatureReach`: a melee-only signature disfavours the ranged free strike, a ranged-only one the charge) scores 0.19, so the tie goes to the suitable one

#### 2. Malice abilities (`MonsterAI:RegisterMaliceAbility{}`)

A **Malice ability** is evaluated exactly once at the start of a non-player
initiative, after start-of-turn triggers resolve and before any normal or minion
actions. The scheduler finds the registered group ability on an acting monster,
checks `ability:CanAfford()`, scores every matching registration from 0-1, and
executes only the highest-scoring candidate that meets its `minimumScore`. The
default threshold is 0.65, the normal cast pipeline spends Malice, and at most
one registered Malice ability is used per turn.

Completed AI Malice casts are remembered in local memory for the current
initiative queue GUID (cleared on a new encounter or Lua reload). Previously
used abilities receive a 0.20 selection-score penalty. The minimum threshold
still uses the original score, so the AI can repeat a good ability when no
worthwhile alternative exists. Aborted or errored casts do not count as uses.

Registrations can use `monsterGroups` with exact group names or IDs, or the
usual `monsters` list. The scoring and execution callbacks receive
`(self, ai, caster, ability, context)`, with execution also receiving the
scoring info. The context includes all acting tokens, matching group tokens,
allies, enemies, the initiative queue and ID, round, and current Malice. If
`execute` is omitted, the framework casts the ability normally.

```lua
MonsterAI:RegisterMaliceAbility{
    id = "Example Group: Battle Blessing",
    monsterGroups = {"Example Group"},
    abilities = {"Battle Blessing"},
    description = "Use Battle Blessing when several acting monsters benefit.",
    minimumScore = 0.65,
    score = function(self, ai, token, ability, context)
        if #context.groupTokens >= 2 then
            return {score = 0.8}
        end
    end,
}
```

#### 3. Prompts (`MonsterAI:RegisterPrompt{}`)

A **prompt** handles abilities that require a secondary targeting choice during resolution (e.g., a Shift destination after a hit, or a Push/Pull direction). Registered with:
- `prompts` -- array of ability name strings this handler responds to. Can be plain names (`"Shift"`) or monster-qualified (`"Decrepit Skeleton:Invoked Ability"`)
- `handler(ai, invokerToken, casterToken, abilityClone, symbols, options)` -- returns a table with `targets` array, or `nil` to fall through to manual prompting
- `{targets = {}}` does not decline an ability chooser (`Invoked Ability`): with one ability on offer the invoke casts it anyway, with no targets, and any prompt inside it still comes up. The Minotaur's retaliation once declined its Charge this way, so the strike prompt inside Charge found no target and went to a person (R6ATBX7P)
- `{decline = true, reason = "..."}` turns the offer down, as a player's Skip would (`HandlePrompt` returns `"skip"`, logged `PROMPT DECLINED`). Use it for self-targeted abilities: given `{targets = {}}` they still resolve on the caster. The War Dog Commando's "Caster May Hide" declines this way when hiding would not stick
- `abilityOverride` -- optional ability in the returned table. Use this when the prompt chooses a concrete synthesized ability as well as its targets; the invoke framework casts the override and preserves its begin/finish callbacks
- `resolvesInvokedAbility` -- optional registration flag. Set it when the handler carries out the whole invoked ability itself (and returns `{targets = {}}`), so the synthesizer does not reject an ability for prompts inside the invoked ability that never come up
- `answersForCaster` -- optional registration flag. When a hero's ability invokes this prompt on an AI-run monster (the monster is the caster), the AI answers it instead of the hero's player. Only for prompts where the monster acts on its own (To the Death!'s free strike); forced movement and other choices about the target stay with the invoker (`MonsterAI.PromptAnswersForCaster`)

**Invoked area abilities** (`MonsterAI:CompletePromptAreaAnswer`, 2026-11-29 Chimera playtest). The power roll only rolls against targets that have a token, so a square alone hits nobody. `HandlePrompt` fills in the creatures for every answer, from a handler or a planned seed:
- A caster burst (`targetType = "all"`) gets every live creature within its range that passes its filter (`PromptBurstTargets`, as `ExecuteAbility` gathers them) when it is answered with only a square or not answered at all. An answer naming creatures is kept, and so is an explicit `{targets = {}}`: the War Dog Amalgamite's Several Arms rider uses it to turn the rider down. With nobody it reaches it is declined (`PROMPT DECLINED`). It needs **no handler**: with none, `HandlePrompt` answers it this way before falling back to the Director or the directorless skip (a player-controlled caster's burst still goes to its player). The Chimera's `Roar - No Malice` and Ram's Defiance (`Target.ID = <<targetid>>`, so only the striker within 2) rely on this. `SynthesizedAbilityPromptsAreHandled` counts it as handled.
- A placed area (cube, line, cone, sphere, cylinder) answered with only `{loc = ...}` gets the shape aimed there (`BuildPlanArea`) as `targetArea` and the creatures inside it. An answer that already names creatures, or carries `targetArea`, is used as it is; a handler can still build its own shape (the Gemstone Dragons' cube follow-ups and the Chimera's Eruption do).
- Every invoke of one cast shares the parent's options table, so an area an AI answer put there is removed before the next answer is applied (`MonsterAI.ApplyPromptAnswer`); an area the cast placed itself is left. Without that, Fire Solo's cube reached the Roar after it.
- Log line: `PROMPT AREA TARGETS`. Test: `../dependencies/lua/bin/lua.exe tests/ai_prompt_area_answer_test.lua`.

**Planned answers** (`ai:SetTargetsForExpectedPrompt{casterid, targets, sleep, abilityName}`, or a trigger handler's `expectedPrompt`). Taken by the next prompt the caster's cast raises. Give `abilityName` when the cast raises more than one prompt: only the prompt for that ability then takes it (`MonsterAI.ExpectedPromptMatches`). An unnamed seed is never taken by a caster burst, which has nothing to aim; before this, Chorus of Destruction's Roar took the shift's square.

The generic `Adjacent Enemy Free Strike Me` handler uses `resolvesInvokedAbility`.
That standard ability is the "one ally adjacent to the target can make a free
strike against them" rider (Goblin Underboss Swordplay, Human Bandit Chief). The
struck hero casts it, so the ally's nested Melee Free Strike prompt would belong
to the hero and go to the host's action bar. The handler instead picks the best
AI-run ally adjacent to the target (a full monster over a minion) and casts that
ally's melee free strike against the target with `ExecuteAbility`, or skips
when there is none. Swordplay then synthesizes like any other signature.

The generic `Free Strike` handler uses `abilityOverride` to choose the best legal
immediate melee or ranged free strike. It deliberately removes charge movement,
does not take control of player-owned creatures, and also recognizes shared
wrapper names such as `Invoked Ability` when every synthesized choice is a Basic
Attack. Monster-qualified prompt handlers are tried first and can fall through
to this generic handler by returning `nil`.

The generic `Push!`, `Pull!`, and `Slide!` handler picks the landing that deals
the most net damage (`PredictForcedMoveDamage`): damage to the invoker's
enemies minus damage to its friends, read from the same preview arrow the cast
uses (through creatures, straight up and the mover's Rebound included). It
mirrors the Collision global rule (1 per square left, +2 into an object or wall,
the pusher's `BonusPushDamageIntoObjects` on a push, less `Forced Movement Damage
Reduction`, the no-damage attributes and "No Collision Damage" objects), counts
the creature hit as well as the mover, 1 each for creatures passed through,
every rebound bounce, and a fall (`creature:PredictedFallDamage`). So it shoves
heroes into walls, into each other and off ledges. Only equal damage falls to
the older tie-breaks: a move at its full distance over a shortened one, altitude
for `vertical_push`/`vertical_pull`/`vertical_slide` (from the ability's altitude
calculator), then the positioning heuristics. A Force Into zone and a slid
object aimed as a missile still come first. Each choice logs `FORCED MOVE` with
its `damage`.

**Forced movement never hits the AI's own side** (David 2026-12-13). Before
damage is weighed, every picker throws out a landing that slams the moved
creature into the invoker or one of its allies (at the end of the move or in a
rebound bounce: `MonsterAI.ForcedMoveHitsFriend`), or that deals any damage to
one of them, a friendly mover included (`PredictForcedMoveDamage`'s third
result). It is a ban, not a penalty: an ally immune to collision damage, which
made such a hit look profitable, is still not hit. When a full-length push
would hit the invoker's side, the handler also tries shorter pushes (the rules
let you move a target fewer squares), preferring the longest. Slides are never
shortened, because a slide that stops short asks the slid creature to "Continue
sliding". With nothing left, a push or slide is declined (`PROMPT DECLINED`,
`{decline = true}`, so no "Continue sliding" follows) and a pull answers with no
movement (`PULL DECLINED`). The same ban applies in
`MonsterAI.BestForcedMoveDamage`, Force Into, and the demons' own picker
(`BestForcedMoveDestination` in `MonsterAIDemons.lua`). Thrown objects already
never hit an ally. Hero AI uses the same code, so AI-played heroes never shove
an enemy into their party either. Test:
`../dependencies/lua/bin/lua.exe tests/ai_forced_move_friend_test.lua`.

Planning can ask the same question ahead of time:
`MonsterAI.BestForcedMoveDamage(invoker, mover, "push"|"pull"|"slide",
distance, originLoc)` gives the most net damage a horizontal forced move could
deal with the invoker standing at `originLoc` (it sets the forced-movement
origin symbols, so "away from the pusher" is judged from that square). The
generic **Knockback** move (`PlanKnockback` in `MonsterAIMonsters.lua`) uses it:
for each reachable square and adjacent target it reads the push distance of
each power roll tier from the ability ("Push 1/2/3"), adjusts it as the rules do
(Stability, Big Versus Little, Forced Movement Increase, the pusher's bonus),
weights each by its chance on 2d10 + Might (a push that would hit the
monster's side counts only as far as it can go without that), and adds
`MonsterAI.knockbackDamageWeight` (0.05) per point of expected damage to the old
preference score. The total is capped at `MonsterAI.knockbackMaxScore` (0.9),
under a signature strike, so the main action still goes first and the push
cannot shove its target out of reach. The plan logs `TARGET PLAN` with
`expected-push-damage`, and the execute strikes the planned target first.

A pull that moves the target always wins. When none does (the target is
blocked at once), the handler considers pulls that leave the target in place
for the collision alone (`StandingPullCollisionValue`): into an enemy creature
or an object, only when a creature pulls an enemy creature. It never pulls a
target into the puller itself (until 2026-12-13 it did when the puller could
afford the hit). When every pull left would hit the puller's side, the handler
answers with no movement (`PULL DECLINED` in the log) instead of asking a
Director. A pull by an object (a trap) never takes a standing pull. Whoever pulls, when no square in reach
moves the target at all, the handler also answers with no movement
(`PULL DECLINED`, "no square the pull reaches moves the target"): a Director
could only Skip, and in directorless play the prompt stalled the AI. Gravity
Well's end-of-turn pull on a creature with no open square closer to the well
is the usual case (2026-12-10).

#### 4. Tactics (`MonsterAI:RegisterTactic{}`)

A **tactic** is a passive scoring modifier that adjusts the edge count when evaluating strike targets. Tactics don't execute anything -- they bias which target/position the AI prefers.
- `id`, `description`
- `score(self, token, tokenLoc, enemy, ability)` -- returns a number (typically 0 or 1) added to the target's edge score, or `nil`

#### Behavior modules (`MonsterAI:RegisterBehavior{}`)

A **behavior** is a switchable piece of a monster's personality. Unlike a
tactic it is **off** unless switched on: by the monster types in its
`monsters` list (or `allMonsters = true`), or by a behavior source. The two
built in, registered at the bottom of `MonsterAITactics.lua`, are (Bully has
an empty `monsters` list, so it is off by default; Avoid Opportunity Attacks
has `allMonsters = true`, so every monster uses it unless it is turned off):

- **Bully**: `targetEdges` adds up to `MonsterAI.bullyMaxEdges` (6) edges to a
  target as its share of Stamina falls to 0 (dying counts as 0), and cancels
  `TargetStaminaBias`. A behavior with `targetEdges` is also stored in
  `tactics`, so every strike planner, squad and free strike uses it.
  Area planners that score targets without edges do not see it.
- **Avoid Opportunity Attacks**: the engine counts opportunity attacks along
  each route. `ai:OpportunityAttackThreat` lists every enemy who could make
  one, wherever they stand (`OpportunityAttackCapableEnemies`, mirroring the
  checks in `creature:OnMove`: no bane on the free strike, can use triggered
  abilities, not grabbed by the mover, the opportunity-attack filter).
  `CalculateMovementPaths` passes it to `CalculatePathfindingArea`'s
  `avoidOpportunityAttacks` for a walk (never a shift), so each square comes
  with the route there that provokes the fewest attacks the movement allows,
  and its `provokes`. An enemy left twice on one route counts once.
  When some square still provokes, `FindAndExecuteMove` scores every move twice
  (`ChooseAvoidingOpportunityAttacks`): from only the squares that provoke
  nothing, then from every square. The second plan wins only when its
  destination provokes and it still scores higher after paying
  `MonsterAI.opportunityAttackPenalty` (0.8) per attack. A safe choice keeps
  the safe squares for the move's execution (`_tmp_oaSafeOnly`, honored by
  `CalculateMovementPaths`). `MoveToken` passes Move's
  `avoidOpportunityAttacks` with the planned square's cost as `budget`
  (`OpportunityAttackMoveOptions`), so the walk follows a route as safe as the
  planned one and no longer; a destination not in `self.paths` keeps to the
  shortest route's length. `self.paths` belongs to the creature whose turn it
  is, so a squad member's walk and the advance fallback pass the member's own
  area (`MoveToken`'s `plannedPaths`). The advance fallback skips squares that
  provoke, and a minion squad member never takes a strike position that
  provokes, nor charges along a line that leaves a hero's reach
  (`OpportunityAttacksAlongCharge`; a free strike kills a minion): with no
  unclaimed target reachable safely it doubles up where the targeting rules
  allow, else holds and sits the strike out. Other monsters' charges are not
  counted. Not covered: planner-only areas larger than
  `self.paths` (a dash) get route-safe paths but no second scoring pass; family
  modules that call `CalculatePathfindingArea` or `Move` themselves don't pass
  the threat; hex maps (the engine ignores it there).

`MonsterAI.HasBehavior(token, id)` answers whether it is on: behavior sources
first (the last one with an answer wins), then the `monsters` list; the panel's
per-type switch can still turn it off. `MonsterAI.RegisterBehaviorSource(id,
fn)` adds a source; Encounter of the Week registers `"eotw"`, which reads the
script's `Monster AI:` lines. `MonsterAI.FindBehavior(name)` matches an id or
alias ignoring case and punctuation. Run
`../dependencies/lua/bin/lua.exe tests/ai_behavior_modules_test.lua`.

#### 5. Trigger handlers (`MonsterAI:RegisterTrigger{}`)

A **trigger handler** decides whether the AI accepts or dismisses a specific optional triggered ability. Registrations can match `abilityGuids`, `abilities`, or the displayed trigger name in `triggers`. Adding `monsters` makes an ability-name or trigger-name registration monster-specific. Matching priority is GUID, monster-qualified ability name, generic ability name, monster-qualified trigger name, then generic trigger name. Trigger names are read through `ActiveTrigger:GetText()`, which also supports power-roll triggers.

The handler receives `(ai, token, triggerInfo)` and returns one of:

- `{activate = true}` -- accept using the default mode.
- `{activate = true, mode = N}` -- accept using the one-based ability mode.
- `{activate = true, retargetid = charid}` -- for a power roll trigger that changes the strike's target (`changeTarget`), the creature it picks, as the trigger panel's picker would (the Bendrak's Warp Perceptions split).
- `{activate = true, chosenTargetId = charid}` -- for a prompt offering several subjects (the front card of a merged group: My Life For Yours when one blast hurts several heroes), the subject picked, as the card's subject picker would. Without it the first candidate is used. The AI's trigger loops answer only a group's front card (`mergedInto == false`): accepting it runs the picked subject and dismisses the rest, while accepting the hidden members one by one ran them all (five heals from one triggered action, 2026-12-04).
- `{dismiss = true}` -- dismiss the trigger.
- `nil` -- leave the trigger for the Director.

One triggered action a round: a card with `free == false` spends it. The rules close such a card once its cost can no longer be paid, but a card raised by an AI cast's damage only casts after that cast ends, so several could be accepted before any paid. `HandleAvailableTriggerClaimed` records the round each creature's triggered action was committed in (`MonsterAI.triggeredActionCommitted`, keyed by charid, `MonsterAI.TriggeredActionRoundKey()`) and turns any later `activate` that round into a dismiss (`TRIGGER DECLINED` in the log). Hostile cards are exempt. A handler that sees several open cards competing for the action should pick the best one itself (Hero AI's My Life For Yours does). With no handler at all, a monster's trigger gets the generic trigger policy (see "Generic answers for monsters"); anything else (an object's trigger) is dismissed in a directorless game (see "Rolls of the monsters the AI plays").

It can also return `expectedPrompt = {targets = ..., casterid = ..., sleep = ..., abilityName = ...}` to pre-seed one nested targeting prompt (see "Planned answers" under Prompts). Registered prompt handlers remain available while the out-of-turn triggered cast resolves.

```lua
MonsterAI:RegisterTrigger{
    id = "Retaliatory Strike",
    monsters = {"Example Monster"},
    abilities = {"Retaliatory Strike"},
    handler = function(ai, token, triggerInfo)
        return {activate = true}
    end,
}
```

#### End Effect (shared, do not re-register per band)

`MonsterAIPrompts.lua` registers one generic `End Effect` trigger handler for
every monster. `MonsterAI.EndEffectDecision` reads the purge behind the trigger
and its Stamina cost from the data, takes it only to end something at least
`endEffectMinimumSeverity` bad (`MonsterAI.conditionSeverity` rates conditions
0-5), and only when the monster keeps the cost again and
`endEffectStaminaReserve` of its Stamina after paying. The choice of effect is
made by `ActivatedAbilityPurgeEffectsBehavior.aiChooser`, a hook the purge
behavior consults before opening its selection dialog for an AI-driven caster:
the worst harm on friends, the best buff on enemies, within the purge's limits.
A band-specific `End Effect` registration would override all of this. Run
`../dependencies/lua/bin/lua.exe tests/ai_end_effect_test.lua` from the codex root.

`ActivatedAbilitySaveEndsToEotBehavior.aiChooser` (also in `MonsterAIPrompts.lua`)
answers the "Save Ends To End Of Turn" picker the same way (Otherworldly Grace /
Blessing with two or more save-ends effects): the worst effect on a friend, or every
harmful one when any number may be chosen. Without it an AI caster stalled on the modal.

#### Generic answers for monsters (prompt and trigger fallbacks)

Added 2026-12-10 so every echelon 1 monster's kit is played without a band
handler for each prompt and trigger. Both are in `MonsterAI.lua` and apply only
to a creature the AI plays as a monster (`MonsterAI.UsesMonsterPromptFallback`:
not player-controlled, not an object). A registered handler always wins.

**Prompt fallback** (`MonsterAI:MonsterPromptFallback`, "Monster prompt
fallback" section; switch `MonsterAI.monsterPromptFallback`). `HandlePrompt`
tries it after registered handlers and the caster burst, where an AI hero gets
`HeroPromptFallback`:

- `targetType = "self"`: accepted, with the caster as the target. "inherit"
  alone kept an earlier answer's square on the cast (Shadow Cloak's shift),
  and the effect then had no creature.
- `targetType = "target"`: an ability with a Heal behavior goes to the most hurt
  ally in range (declined when nobody is hurt); one whose name says ally/allies/
  friend goes to allies next to an enemy; anything else to enemies in range that
  pass its filter, most worn down first. `GetNumTargets` sets how many.
- `emptyspace`/`anyspace` with a Relocate Creature behavior (the caster moves
  itself): `MonsterAI:BestRelocationSquare` picks a square it can strike from
  (melee: next to an enemy; ranged: within 5, not adjacent), never its own, and
  declines when nothing beats staying put.
- Ability choosers (Augmented Ability) and every other shape: no answer.
- Logs `PROMPT RESOLVED ... result=automatic (monster fallback)` or `PROMPT DECLINED`.

`SynthesizedAbilityPromptsAreHandled` counts these prompts as handled
(`fallbackAnswers = "monster"`, `MonsterAI.MonsterFallbackAnswers`), so the
generic AI now plans abilities whose only gap was such a prompt.

**Order prompts.** An Invoke Ability or Power Table Effect with "Prompt When
Resolving" asks which target resolves next through the action bar's
`chooseTarget` event, not through `HandlePrompt`. `chooseTarget`
(`DrawSteelActionBar.lua`) first asks `MonsterAI.AnswerTargetChoiceForAI`, which
answers for a fallback monster or an AI hero while the AI runs here: the first
candidate still on the map, in the order listed (`AI:: TARGET ORDER`). The
monster path of `SynthesizedAbilityPromptsAreHandled` no longer rejects these.

**Trigger fallback** (`MonsterAI:MonsterTriggerFallback`, "Monster trigger
fallback" section; switch `MonsterAI.monsterTriggerFallback`).
`HandleAvailableTrigger` uses it for an optional trigger with no registered
handler: taken when it costs no Malice, dismissed (`TRIGGER DECLINED`) when it
does. The cost is the card's `heroicResourceCost` plus Malice its ability spends
through a Replenish "expend" behavior. The one-triggered-action-a-round rule
still applies. Register a band trigger only when the decision should depend on
the situation, or when a Malice-costing trigger is worth paying for.
`AssessSupport` reports such triggers as generic.

Test: `../dependencies/lua/bin/lua.exe tests/ai_monster_fallback_test.lua`.

#### 6. Villain actions (`MonsterAI:RegisterVillainAction{}`)

A **villain action** is scored after a turn's `EndTurn` events finish and before
the initiative queue advances. The scheduler enforces the shared one-per-round
budget and the per-encounter used state. The rules allow villain actions in any
order and any round, but they are meant to go 1, 2, 3: each villain offers its
lowest-numbered unused villain action. Before round 3 that is the only one tried,
so the ult never comes early; from round 3 on, when it has no legal plan the next
unused one is tried. So a villain that shows up in round 2 opens with
`Villain Action 1`, and one that missed a round still gets all three. A slot with
an empty name is skipped, because casting it never marks it used.

Scores are normalized to 0-1. At a window with `N` legal opportunities remaining
including the current one, the use chance is `1 - (1 - score)^(1/N)`. If no later
legal window remains, the highest-scoring valid action is forced so the round's
budget is not wasted. The normal ability cast pipeline marks a successful action
used and spends the shared budget.

```lua
MonsterAI:RegisterVillainAction{
    id = "Example Villain: Dark Arrival",
    monsters = {"Example Villain"},
    abilities = {"Dark Arrival"},
    description = "Use Dark Arrival when it has useful targets.",
    score = function(self, ai, token, ability, context)
        return {score = 0.75}
    end,
    execute = function(self, ai, token, scoringInfo, ability, context)
        ai:ExecuteAbility(token, ability)
    end,
}
```

### Scoring Model

The AI's decision-making is score-based:

1. **Move scoring**: Each move's `score()` is called. The move with the highest `score` value wins. Generic moves like free strikes use low scores (0.2) so monster-specific moves are preferred.
2. **Target scoring within a move**: `FindBestMoveToUseStrike` iterates every reachable tile, evaluates valid targets from that position, and picks the tile that maximizes `numTargets + edges*0.1 - movementCost*0.001`.
3. **Edge adjustments**: For each potential target at each position, active tactics add/subtract from the edge score. Line of sight obstruction subtracts 1 edge. Being a ranged attacker adjacent to enemies subtracts 1 edge.
4. **Score weights**: a monster's properties can carry `aiScoreWeights`, a list of `{move = <move id>, weight = <multiplier>}` set in the EotW Monster AI tab. `FindAndExecuteMove` multiplies each registered move's score (and its `maxScore`, for the skip check) by its weight, and `FindBestSynthesizedAbilityMove` does the same for generic-AI moves, keyed `"Synthesized: <ability name>"` (`MonsterAI.SynthesizedMoveId`). Weight 0 skips the move without scoring it. The weighted scoring info is a copy carrying `unweightedScore` and `scoreWeight`. Malice registrations are weighted by id with the caster's weight: the 0-1 score is clamped, then multiplied, before the `minimumScore` check, and a monster weighted 0% is never picked as the caster (another band member still may be). Villain actions and minion squad strikes are not weighted. Helpers: `MonsterAI.ScoreWeights(props)`, `ScoreWeight`, `SetScoreWeight`, and `MonsterAI.WeightableMoves(props)` (in `MonsterAISupport.lua`) for the list a monster can weight, which includes moves needing an ability a condition or ongoing effect grants (Escape Grab from Grabbed). Tests: `tests/ai_advance_test.lua`.

### Multi-mode abilities in the generic AI

An ability with modes (`multipleModes` true or `"variations"`, two or more
entries in `modeList`: "Normal" / "2 Malice", Shield Bash's enemy or ally,
Haymaker's variation) asks for a mode when cast, so `GetSynthesizedAbilityProfile`
refuses it. `FindBestSynthesizedAbilityMove` therefore plans it as one view per
mode (the "Modes" block before `GetSynthesizedAbilityProfile` in `MonsterAI.lua`,
moved from Hero AI on 2026-12-10, so monsters and AI heroes share it):

- `MonsterAI.ModeViews(token, ability)` builds a view per mode, cached per
  source ability: a copy with only that mode's behaviors (`modesSelected`), or
  the mode's own variation ability, with `resourceNumber` worked out for that
  mode ("2 when Mode = 2 else 0"). `MonsterAI.ExpandModes(token, abilities)`
  offers the views whose mode the creature can use now (the mode's condition
  and `CanAfford` for that mode). `MonsterAI.HasCastModes(ability)` says
  whether an ability has modes.
- A view carries `_tmp_aiMode`, `_tmp_aiModeSource` and `_tmp_aiModeName`;
  `ExecuteAbility` casts it as its source in that mode (`SwitchModes`,
  `symbols.mode`, `modeResolved`). Views share the source's name, so they share
  its score weight (`Synthesized: <name>`), its claim by a hand-written move,
  and its once-per-turn use.
- Malice a mode spends through an "expend" Replenish behavior instead of its
  cost (Spinous Tail Swing, Trick Crossbow) is stored as
  `_tmp_aiModeMaliceExpend` and added by `SynthesizedMaliceCost`. With the
  usual Malice penalty in `ScoreSynthesizedAbilityPlan`, a Malice mode with the
  same plan scores below the free one, so **the generic AI does not spend Malice
  on mode upgrades**; it plays the free mode. Spending it well needs
  hand-written AI.
- A view that dropped some of its source's behaviors does not count as harmful
  just for its Strike keyword (`_tmp_aiModeDroppedBehaviors`): Shield Bash's
  "Target Ally" modes keep the keyword but not the damage.
- The planner does not check a mode's per-target Target Filter while planning.
  `ExecuteAbility` refuses a target that fails it, and the move counts as failed.
- `ai:GetSynthesizedProfileAnyMode(token, ability)` is the report version (the
  bestiary assessment, the Monster AI panel): the best mode's profile, whether
  or not the mode is usable now.

Tests: `tests/ai_support_assessment_test.lua` (the views and the assessment),
`tests/ai_synthesized_repeat_test.lua`.

### Casual Mode: monsters spare heroes

In an Encounter of the Week game on Casual (`MonsterAI.CasualInForce()`, which
asks `EncounterOfTheWeekGame.CasualInForce`), a monster avoids strikes that
could kill a hero or drop one to dying. It never refuses them: with nothing
better it still strikes. Heroes attacking (including Hero AI heroes) are never
limited. The code is the "Casual Mode: monsters spare heroes" block after
`MonsterAI.TargetStaminaBias` in `MonsterAI.lua`.

- **The test** (`MonsterAI.CasualTargetFactor(caster, target, ability, extra)`):
  only a hero target and a strike (the Strike keyword or a free strike).
  `CasualStrikeDamage` reads the damage from the power roll tiers ("7 fire
  damage; ...", "2 + M damage" adds the characteristic); a free strike is its
  flat free strike damage. 97% of bestiary strikes get an estimate (measured
  2026-12-07); the rest (damage not in tier text) are never spared.
  - Could kill: best tier + `casualKillMargin` (2) brings the hero to
    `KillThresholdStamina` (minus half max Stamina) -> `casualKillFactor` (0.2).
  - Would drop to dying: the average hit (tiers weighted 0.3/0.45/0.25) brings
    it to 0 or below -> `casualDyingFactor` (0.6). A hero already dying passes.
  - Temporary Stamina counts toward the hero's Stamina.
- **Targets**: `FindValidTargetsOfStrike` adds `CasualTargetEdges` last, sized
  so the target's `1 + 0.1*edges` is multiplied by the factor (edge reason
  `casual: could kill ...`). Every planner and band ranking reads edges, so a
  monster that can reach a safer hero plans and strikes that one instead.
  Minions are skipped here: the squad planner does it.
- **Moves**: `CasualMoveScore` runs after `AdjustMoveScore` in `ScoreMoves`.
  If the plan still strikes such a hero (its `strikePlans` entry at the plan's
  `loc`, or the info's own `targets`/`target`), the score is multiplied by the
  worst factor on a copy (`casualFactor`), logged as `AI:: CASUAL SPARE`.
  Synthesized single-target plans get the same through `CasualSynthesizedScore`.
- **Minion squads**: `PlanMember` adds `CasualSquadPenalty` to each option's
  cost, counting one free strike per squad-mate already assigned to that hero
  (the rules add those to the hit): `casualSquadKillPenalty` (10000000) if the
  volley could kill, `casualSquadDyingPenalty` (1000000) if it would drop the
  hero to dying, else `casualSquadWindedPenalty` (100000) if the hero is
  Winded (`IsWinded`: Stamina at or below half; a dying hero counts). Each
  squad-mate already on a target costs 10000 and at most 3 stack on one (6 for
  two-strike minions, `ActivatedAbility.SquadStackLimit`), so every penalty
  outweighs any pile-up: minions stack on a hero who is not Winded, and hit a
  weaker one only when every healthier one is out of reach or full. The
  assignment log names it. Squads only: single monsters use the dying and kill
  checks, not Winded. Tested in `tests/ai_squad_volley_test.lua` (the Casual block).
- **Not covered**: area attacks, Malice abilities, villain actions, triggered
  strikes and opportunity attacks, damage from forced movement or ongoing
  effects, and band moves whose plan records no targets.
- Test: `../dependencies/lua/bin/lua.exe tests/ai_casual_spare_test.lua`.

### Deadly Mode: monsters go for the kill

In an Encounter of the Week game on Deadly (`MonsterAI.DeadlyInForce()`, which
asks `EncounterOfTheWeekGame.DeadlyInForce`), a monster weighs each strike by
its real chance to drop a hero to dying or kill one. Heroes attacking
(including Hero AI heroes) are unaffected. EotW also turns Bully on for every
monster on Deadly (`ScriptAIBehaviorSetting`). The code is the "Deadly Mode:
monsters go for the kill" block right after the Casual block. David 2026-12-07;
unit-tested, NOT live-tested.

- **The chances** (`MonsterAI.HeroStrikeOdds(caster, target, ability, extra)`):
  only a hero target and a strike. `StrikeTierDamages` reads each tier's damage
  (as Casual does) and the roll bonus (the best characteristic named in the
  roll, else `2d10 + N`); `PowerRollTierOdds(bonus, edges)` is the exact 2d10
  tier distribution (natural 19-20 always tier 3; same rule as
  `HeroAI.TierOdds`). Net edges are taken as 0. Dying = the tiers that take a
  hero above 0 to 0 or below but not dead; kill = the tiers that reach
  `KillThresholdStamina`. A free strike is flat: certain or nothing.
- **The bonus** (`DeadlyStrikeBonus`): `deadlyDyingBonus` (1.5) x dying +
  `deadlyKillBonus` (4) x kill. Moves score about 0.2 to 3, so a sure kill
  beats any move that kills no one.
- **Targets**: `FindValidTargetsOfStrike` adds `DeadlyTargetEdges` (10 per
  point of bonus, edge reason `deadly: dying 45% kill 10%`), cached in the
  planning memo's `deadlyBonuses`. Minions are skipped here.
- **Moves**: `DeadlyMoveScore` runs after `CasualMoveScore` in `ScoreMoves` and
  adds the bonus for each distinct hero the plan strikes (a hero struck twice
  counts once, at its best), on a copy (`deadlyBonus`), logged as
  `AI:: DEADLY KILL SEEK`. Only moves already scoring above 0. Synthesized
  single-target plans get it through `DeadlySynthesizedScore`. The maxScore
  shortcut does not skip a strike move on Deadly (`DeadlyMayRaise`).
- **Minion squads**: `PlanMember` subtracts `DeadlySquadBonus` from each
  option's cost: the dying and kill chance this minion's free strike adds to
  the volley (one free strike per extra attacker), x `deadlySquadDyingBonus`
  (20000) / `deadlySquadKillBonus` (50000). Each squad-mate already on a target
  costs 10000, so minions pile onto a hero they can drop or kill and spread
  once more hits add nothing. Logged as `deadly: volley ...` on the assignment.
  Tested in `tests/ai_squad_volley_test.lua` (the Deadly block).
- **Not covered**: the same gaps as Casual (area attacks, Malice abilities,
  villain actions, triggered strikes, forced-movement damage, band moves that
  record no targets), and real edges/banes on the roll.
- Test: `tests/ai_casual_spare_test.lua` (the Deadly half).

### Decision Logging

The framework writes structured decision records to `Player.log` through a
single `print()` call per record. Every line begins with `AI::` and names the
event followed by stable `key=value` fields. Turn, actor, action category, move
registration, ability, score, plan, targets, result, and rejection reason are
included whenever they apply.

Normal turn logging includes:

- Initiative and actor start/finish events.
- Every move registered for the monster that is disabled, missing an ability,
  unaffordable, rejected by scoring, or accepted as a legal candidate.
- The selected move's exact category (`Main Action`, `Maneuver`, and so on),
  registration ID, ability names, score, and winning plan.
- Every issued movement and every ability cast, including readable target
  names and cast completion time.
- Malice, villain action, prompt, trigger, minion squad, and synthesized-move
  decisions.

Use `ai:LogDecision(event, fields)` for new framework or band diagnostics so
the current turn/move context is retained. A score callback may return a second
string value when it returns `nil`; the framework records that value as the
specific rejection reason:

```lua
return nil, "requires at least two enemies in the burst"
```

Avoid per-path-tile prints. Summarize the winning target plan instead so the
actual action names and decision sequence remain readable.

### The planning memo

`ai:PlanningMemo()` holds answers that cannot change until the AI yields or
acts: which enemies an ability may target from where the token stands, line of
sight from a square to an enemy (keyed by charid and `loc.str`, so every move
scored shares it), the engine's movement area per creature, spot, allowance
and flags (`ai:PathfindingArea`, which `CalculateMovementPaths` uses; it hands
out a copy), charge probes, and the engine's charge route cache (which also
keeps one walking move-cost function per mover and spot, with its step costs). The engine resumes the AI at most once a frame and nothing else runs
while it plans, so the memo starts empty each frame; `MoveToken` and
`ExecuteAbility` also clear it, because the AI's own actions change the board
without yielding. Reuse it for any new per-square planning query whose answer
depends only on the board, and key by the objects asked about.

### Profiling

`/aiprofile on` (the `dev:aiprofile` preference; `off`, `report`, `reset` also
work) makes every monster turn print an `AIPERF::` report to `Player.log`. One
report covers the initiative choice that picked the group and the turn itself.
It is built from three measurements, all at the top of `MonsterAI.lua`:

- **Sections** (`ProfBegin`/`ProfEnd`, or `ProfWrapMethod` at the bottom of the
  file): named blocks that never yield. Reported as a call tree and a flat list
  ranked by self time. Do not wrap or section anything that can yield.
- **Slices**: each run of AI code between yields, timed at the outermost
  `RunYieldingFunction` resume. Nothing else runs on the main thread during a
  slice, so the longest slice is the freeze a player sees.
- **Phases** (`ProfPhaseBegin`/`ProfPhaseEnd`): wall-clock spans that may yield
  (the turn, each actor, each cycle, each move's execution), with the AI compute
  spent inside each.

`os.clock` has 1ms resolution on Windows, so single calls read as 0 or 1ms, but
totals over many calls are accurate. Profiling adds roughly 10% to measured
time. The profiler's file-local functions are stubbed as globals in the AI tests
that load sections of `MonsterAI.lua`; add them to any new test that does so.

### Key Helper Methods

| Method | What it does |
|---|---|
| `ai:FindBestMoveToUseStrike(token, ability, scorefn?)` | Finds the best reachable tile to use a strike ability from. Returns `loc, score` |
| `ai:FindBestMoveToUseBurst(token, ability, scorefn?)` | Same but for burst/area abilities (targetType "all") |
| `ai:FindBestLinePlan(token, ability, options?)` | Scores line areas aimed at candidate tokens or locations. Supports `candidates`, `scorefn`, `symbols`, `checklos`, and placed-line `locOverride`; returns the best plan with its endpoint, targets, and score |
| `ai:FindValidTargetsOfStrike(token, ability, loc, range?)` | Returns sorted array of `{token, loc, charge, edges}` for valid targets from a position |
| `ai:ExecuteAbility(casterToken, ability, targets?, options?)` | Displays a three-pulse labeled telegraph for placed target areas, preserves the full area target list, invokes the original target type, and waits for resolution |
| `ai:Speech(token, text, options?)` | Makes a token say something (text can be a string or array for random selection). See "Speech audiences" below |
| `ai:SpeakNow(token, text, options?)` | Shows the speech bubble at once without casting, so several tokens can talk together. Same lines and options as `Speech` |
| `ai:RunConcurrently(fns, stagger?)` | Runs yielding actions side by side, each starting `stagger` seconds after the last; raises the first error once all finish |
| `ai:FindMostSeniorInitiativeGroupMember(tokens)` | Chooses a live initiative-group leader by non-minion status, squad captain status, then highest EV; exact ties retain token order |
| `ai:FindReachableConcealment()` | Finds the nearest reachable concealed tile with no enemy adjacent |
| `ai:StaysHiddenAt(token, loc)` | True when the creature would stay Hidden at `loc`: concealment or cover from every relevant enemy, and no enemy adjacent |
| `ai:EnemyAdjacent(token)` | True when a live enemy is next to the creature (where it stands, or where `ExecuteWithTheoreticalMovementLoc` put it). An adjacent enemy always sees a hidden creature, so every AI hide checks this |
| `ai:FindClosestEnemy()` | Returns the nearest enemy token |
| `ai:DistanceFromNearestEnemy(token)` | Returns distance to the closest enemy |
| `ai:SetTargetsForExpectedPrompt(options)` | Pre-sets targets for the next prompt callback (used for complex combos) |
| `MonsterAI.Sleep(seconds)` | Coroutine yield for pacing/animation |

### Speech audiences

A monster's line is in its group's tongue by default (`CurrentlySpokenLanguage`
favours the language whose `speakers` names its group: goblins speak Szetch), so
players whose heroes don't know it see scrambled text. That is right for orders,
rallying cries, ability-name callouts, self-talk and roars. A line said **to the
heroes** -- a taunt, a threat, a boast meant to scare them -- is wrapped with
`MonsterAI.ToHeroes`, by convention aliased `H` at the top of each band file:

```lua
local H = MonsterAI.ToHeroes
ai:Speech(token, {"Knockback!", H"I'll give you a good shove"})
```

A wrapped line is spoken in `creature:LanguageForHeroes()` (`ChatPanel.lua`): the
language the speaker knows that the most live heroes on the map know, the higher
`commonality` on a tie (Caelian 10, others 5), else its own tongue. A demon that
shares none with the heroes stays scrambled. It ignores a language the Director
picked in the chat panel. `options.to = "heroes"` marks every line of one call;
`options.language` (an id or a name) overrides both. Each bubble logs
`AI:: SPEECH actor=... to=heroes|allies language=...`. `Speech` passes the language
to the Speech ability through `languageOverride` on its temporary clone. Rules
feedback outside the AI ("I can't be Frightened!") also uses `LanguageForHeroes`.
The marks for every existing line and the rules behind them are in
`../MONSTER_SPEECH_AUDIENCE_PLAN.md` (parent repo). Run
`../dependencies/lua/bin/lua.exe tests/ai_speech_language_test.lua`.

### Standard Score/Execute Generators

Two helpers reduce boilerplate for simple strike-based moves:

```lua
-- Returns a score function that uses FindBestMoveToUseStrike
GenerateStandardStrikeScoreFunction(score)

-- Returns an execute function that moves then uses the strike
GenerateStandardStrikeExecuteFunction()
```

## How to Add AI for a New Monster

### Step 1: Identify the Monster's Abilities

Open the monster's YAML file in `compendium/bestiary/`. The key field is `monster_type` (e.g., `"Goblin Warrior"`) -- this is what you match against in the `monsters` array. Look at `innateActivatedAbilities` for the ability names, keywords, ranges, and targeting.

### Step 2: Choose and Register the Band Module

Prefer one `MonsterAI<BandName>.lua` module for a cohesive monster band. Reuse
an existing band module when present. For a new file, create a safe baseline and
register it in the Monster AI CodeMod with `mcp__dmhub__register_lua_file`; do
not edit `main.lua`. Put the band's moves, prompts, triggers, villain actions,
and monster-filtered tactics together in that module.

### Step 3: Register Moves in the Band Module

For each ability or combo the monster should use, add a `MonsterAI:RegisterMove{}` call. Example for a simple strike:

```lua
MonsterAI:RegisterMove{
    id = "Razor Claws",           -- unique ID, typically matches ability name
    category = "Main Actions",     -- or "Maneuvers", "Basic Strikes"
    monsters = {"Ghoul"},          -- monster_type strings from the YAML
    abilities = {"Razor Claws"},   -- ability name(s) that must be present and affordable
    description = "Ghoul's preferred melee attack.",
    score = GenerateStandardStrikeScoreFunction(1),
    execute = GenerateStandardStrikeExecuteFunction(),
}
```

### Step 4: Choose a Score Value

Score values determine priority. Guidelines:
- **0.2** -- Generic fallback (free strikes). Monster-specific moves should always score higher
- **0.5 - 0.8** -- Situational moves (hide, maneuvers with conditions)
- **1.0** -- Standard signature ability
- **1.5 - 2.5** -- Powerful or malice-costing abilities that should be preferred when available
- Return `nil` from `score()` if the move can't be used (no targets in range, conditions not met)

### Step 5: Write the Score Function

The score function evaluates whether the move is viable and how good it is. Common patterns:

**Simple strike** -- use the standard generator:
```lua
score = GenerateStandardStrikeScoreFunction(1),
```

**Strike with custom target preference** -- provide a scoring function:
```lua
score = function(self, ai, token, ability)
    local loc, score = ai:FindBestMoveToUseStrike(token, ability, function(targetToken, edges)
        -- the house default: a slight lean toward the enemy with the most Stamina
        return 1 + (edges or 0)*0.1 + MonsterAI.TargetStaminaBias(targetToken)
    end)
    if loc ~= nil then
        return {score = score, loc = loc}
    end
end,
```

Target scorers lean slightly toward healthy enemies, not wounded ones, so
monsters do not focus down the hero closest to dying (that is not fun to play
against). Use `MonsterAI.TargetStaminaBias` rather than writing your own
Stamina term, unless the monster's printed tactics call for picking on the
wounded. If you do need a hero's Stamina fraction, divide by
`properties:MaxHitpoints()`: the `max_hitpoints` field on a hero is a stale
default of 10, not the real maximum.

**Burst/area ability** -- use `FindBestMoveToUseBurst`:
```lua
score = function(self, ai, token, ability)
    local loc, score = ai:FindBestMoveToUseBurst(token, ability, function(targetToken)
        if targetToken:IsFriend(token) then return -1 end  -- avoid allies
        return 1
    end)
    if loc ~= nil and score >= 2 then  -- only use if hitting 2+ enemies
        return {score = score * 0.5, loc = loc}
    end
end,
```

**Conditional availability** -- return `nil` when conditions aren't met:
```lua
score = function(self, ai, token, ability)
    if token.properties:HasNamedCondition("Hidden") then
        return nil  -- don't use this if already hidden
    end
    -- ...
end,
```

### Step 6: Write the Execute Function

The execute function performs the move. Standard pattern:

```lua
execute = function(self, ai, token, scoringInfo, ability)
    -- 1. Move to the chosen position
    local path = token:Move(scoringInfo.loc, {maxCost = 10000, ignoreFalling = false})
    ai.Sleep(0.5)

    -- 2. Optional: say something for flavor
    ai:Speech(token, {"Attack!", "Take this!"})
    ai.Sleep(0.5)

    -- 3. Find targets and execute the ability
    local targets = ai:FindValidTargetsOfStrike(token, ability, scoringInfo.loc)
    ai:ExecuteAbility(token, ability, targets)
end,
```

For burst abilities, omit the targets parameter:
```lua
ai:ExecuteAbility(token, ability)  -- auto-targets all in range
```

For placed cube, line, cone, and map areas, pass the original ability plus the
chosen shape and every filtered creature inside it:
```lua
ai:ExecuteAbility(token, ability, targets, {
    symbols = {targetArea = area},
    targetArea = area,
})
```

Do not rewrite an area ability to `target` or replace its `numTargets`. The
execution helper preserves the supplied area target list and passes the shape
through the normal `Cast()` contract.

### Step 7: Handle Prompts (If Needed)

If the monster's ability triggers a secondary prompt (e.g., forced movement direction, a sub-ability invocation), add a prompt handler in `MonsterAIPrompts.lua`:

```lua
MonsterAI:RegisterPrompt{
    prompts = {"Monster Name:Ability Name"},  -- or just "Ability Name" if generic
    handler = function(ai, invokerToken, casterToken, abilityClone, symbols, options)
        -- Calculate best target/location for the prompt
        -- Return {targets = {{token = someToken}}} or {targets = {{loc = someLoc}}}
        -- Add abilityOverride = concreteAbility when resolving a synthesized chooser
        -- Return nil to fall back to manual prompting
    end,
}
```

### Step 8: Register Tactics (If Needed)

If the monster benefits from a positioning tactic not already registered, add it in `MonsterAITactics.lua`:

```lua
MonsterAI:RegisterTactic{
    id = "My Tactic",
    description = "Description of what the tactic does.",
    score = function(self, token, tokenLoc, enemy, ability)
        -- Return a number (typically 1) to add an edge for this target
        -- Return nil or 0 for no bonus
    end,
}
```

Note: tactics apply to ALL monsters unless filtered with a `monsters` array.

### Multi-Ability Combos

For monsters that should combo abilities (e.g., Leap then Razor Claws), list multiple abilities:

```lua
MonsterAI:RegisterMove{
    id = "Leap and Claw",
    monsters = {"Ghoul"},
    abilities = {"Leap", "Razor Claws"},  -- both must be present and affordable
    score = function(self, ai, token, leapAbility, razorClawsAbility)
        -- score function receives abilities in order
    end,
    execute = function(self, ai, token, scoringInfo, leapAbility, razorClawsAbility)
        -- execute both in sequence
        ai:ExecuteAbility(token, leapAbility, leapTargets)
        ai.Sleep(0.5)
        ai:ExecuteAbility(token, razorClawsAbility, clawTargets)
    end,
}
```

Use `ai:SetTargetsForExpectedPrompt{}` if the first ability triggers a prompt that should be auto-resolved for the combo.

## "Similar to": borrowing another monster's AI

A monster's properties can name another monster type in `aiSimilarTo` (a
`monster_type` string). The AI then plays it with that monster's hand-written
AI, for every ability the two share by name. It is for reskinned or homebrew
monsters built from a book stat block. Authors set it in the **Monster AI** tab
of the character sheet in an EotW authoring game
(`EncounterOfTheWeek/EncounterMonsterAssessment.lua`). The tab also lists what
the AI will do with each part of the kit.

The helpers are at the "Similar to" section of `MonsterAI.lua`:

- `MonsterAI.AIMonsterTypes(props)` returns `{own, similar}`. Registrations
  listing either type apply: moves, Malice, villain actions, tactics and
  behaviors (through `MoveMatchesMonster` / `HasBehavior`), plus the
  monster-qualified trigger and prompt lookups (own type first).
- `MonsterAI.AIMonsterType(props)` returns the similar type, or the monster's
  own type when it has none. Band code that asks "which monster is this?" must
  use it, not `monster_type` (the band `MonsterType` helpers already do).
- The Monster AI panel's per-type switches (`disabledForMonsters`) stay keyed
  by the monster's own type.
- `AssessSupport` counts the similar type's registrations as the monster's
  own, and never reports them as stale. Its result carries `similarTo`.

An unset "Similar to" used to cost a homebrew monster all of that AI silently:
the Prince of Slime (playtest 2026-11-28, N13) had every Human Blackguard ability
by name, no "Similar to", and never used a villain action, Parry! or the swing
moves. Now, with "Similar to" unset, the monster plays as the hand-written type
its kit clearly matches (David 2026-11-28):

- `MonsterAI.SuggestSimilarMonsterType(props)` finds the hand-written type whose
  registered move, villain-action and monster-qualified trigger names the
  monster's own kit shares: at least `MonsterAI.similarSuggestMinimumMatches`
  (3), and no other type with as many on different names. Never for a type with
  hand-written AI of its own, and never with no `monster_type` (heroes, objects).
- `MonsterAI.SimilarMonsterType` returns the author's choice
  (`MonsterAI.ChosenSimilarMonsterType`, the raw `aiSimilarTo`) or else that
  match (`MonsterAI.KitSimilarMonsterType`, remembered per monster type for
  `similarGroupCacheSeconds`; `MonsterAI.ClearSimilarCache()` forgets, and
  `InvalidateSupport` calls it). So `AIMonsterTypes`, `AIMonsterType` and
  `SimilarMonsterGroup` all use the match.
- `aiSimilarTo = MonsterAI.similarToOwnAI` ("(own)") turns the match off: the
  Monster AI tab's dropdown shows the match as the unset choice and "None (its
  own AI)" stores it.
- `AssessSupport` reports `similarFromKit` and `similarShared`; the EotW
  assessment lists a low-severity note naming the match so its author checks it.

Across the bestiary (2026-11-28) 4 of the 617 monsters with no AI of their own
match a type, all sensible (Dame Cornelia -> Human Blackguard, Ankheg -> Arixx,
Last Laugh -> Gnoll Carnage, War Dog Portalite -> War Dog Teletalite).

Band Malice (`monsterGroups` registrations) matches the monster's own group or
the group of the bestiary monster it is similar to
(`MonsterAI.SimilarMonsterGroup`, remembered for
`MonsterAI.similarGroupCacheSeconds`), so a reskin filed in a homebrew group
still spends the base band's Malice. It can only spend Malice it has, though:
the abilities come from its own monster group's data, matched by name. Run `../dependencies/lua/bin/lua.exe tests/ai_behavior_modules_test.lua`
and `tests/ai_support_assessment_test.lua` for coverage.

## Bestiary support assessment

`MonsterAISupport.lua` works out, from a bestiary entry with no token or
combat, how much of a monster's kit the AI will use:
`MonsterAI.AssessSupport(props)` (or `MonsterAI.AssessBestiarySupport(monsterid)`,
remembered for 60 s; `MonsterAI.InvalidateSupport` forgets). It reads the
loaded registries rather than the `.lua` text, so it reports exactly what the
AI runs:

- Each of the monster's own abilities (innate plus trait-granted), villain
  actions, band and own Malice, and triggered actions gets a status: tailored
  (registered for this monster or its band), generic (a shared move), squad
  (minion signature), synthesized (`GetSynthesizedProfileAnyMode`, which tries
  each mode of a multi-mode ability and takes `{ignoreImplementation = true}`
  so "blocked only by automation" can be reported), automatic (mandatory
  trigger), narrative, or unused with a plain reason.
- Every `Register*` call stamps `registeredAt` ("MonsterAIGoblins.lua:352"), so
  the report points at the hand-written AI.
- Registrations naming abilities or triggers the monster lacks are listed as
  stale.
- The level is Minimal (signature unusable), Basic, Capable (60% weighted
  coverage, villain actions handled; generic-only AI tops out here) or
  Tailored (hand-written, 90%, no unhandled optional triggers).

**Keep it in step with the registries:** a new kind of registration the AI
runs must be counted in `AssessSupport`, or monsters that rely on it will read
as unsupported. The Encounter of the Week bestiary assessment
(`EncounterOfTheWeek/EncounterMonsterAssessment.lua`) is the consumer. Run
`../dependencies/lua/bin/lua.exe tests/ai_support_assessment_test.lua` from the
codex root.

## Existing Monster AIs

Currently implemented in `MonsterAIMonsters.lua`:

| Monster Type | Moves |
|---|---|
| *(Generic - all monsters)* | Charge and Free Strike, Ranged Free Strike, Knockback, Grab, Aid Attack |
| Goblin Warrior | Spear Charge, Bury the Point |
| Goblin Assassin / Goblin Pirate Assassin | Sword Stab, Shadow Chains, Hide in Concealment |
| Bugbear Channeler | Shadow Drag, Twist Shape, Blistering Element |
| Ryll | Two Shot |
| Ghoul | Razor Claws, Leap and Claw |
| Zombie | Clobber and Clutch, Zombie Dust |
| Skeleton | Bone Shards, Bone Spur |
| War Spider | Trigger: Skitter |

## Tips

- The `monster_type` field in the YAML must match the `monsters` array exactly (it is case-sensitive).
- Generic moves (no `monsters` array) are available to all monsters as fallbacks. Keep their scores low.
- `ai.Sleep()` calls add pacing between actions so the DM can follow what is happening. Use 0.3-1.0 seconds between steps.
- `ai:Speech()` accepts a string or an array of strings (picks one at random). Good for flavor.
- The AI iterates up to 6 action cycles per token, so a monster can use a maneuver + a main action + more if it has the resources.
- Abilities must be affordable (`ability:CanAfford(token)`) or the move is skipped. The framework checks this automatically before calling `score()`.
- The scoring info table returned from `score()` is passed directly to `execute()` as `scoringInfo`. You can store arbitrary data in it (e.g., a pre-computed target list).
- Minions are handled automatically via `ExecuteSquadStrike` -- you generally don't need to register moves for them.
- The DM can enable/disable individual moves per monster type via the Monster AI panel.

### Charge routes and failed movement

Ground charges are planned on candidate landing squares within melee range, not
on the occupied target square. `ChargeProbe` asks the engine for every working
no-jump route to those squares in one call (`CharacterToken:FindChargeRoutes`,
cheapest first, exactly what `PlanCharge` would find square by square) and then
applies the AI's own checks: height-aware reach and routes that already failed
this turn. Generic straight-line previews interpret the
input altitude as an offset above ground and must not receive a target token's
absolute altitude for charge planning. Execution revalidates the landing and uses
its charge segment's zero-altitude `loc` with straight-line walking; the absolute
`expectedLoc`/destination is used to verify arrival. Jump-assisted charge plans
are not currently selected by the AI. Synthetic leap combos retain their separate
probe and ability execution.

A charge never squeezes: the engine's charge planner rejects any step the full
creature cannot fit at, so a 2x2 cannot end a charge beside a pillar half a
square off the grid (7V75VX52, E7ZM6G6F). `CalculateMovementPaths` also always
offers the creature's own square at cost 0, because the engine's path search
drops every square the full creature cannot fit at, its own included, and a
creature stuck squeezed or boxed in used to pass every turn.

A charge moves the creature once, so every target of a multi-target Charge
strike must be hit from one landing. `FindValidTargetsOfStrike` still plans a
landing per target; `ai:SelectChargeTargets(token, ability, candidates,
numTargets?, scoreOf?)` turns that into one plan (no charge, or one shared
landing that every chosen target carries as `charge`). The strike planners,
the synthesized moves and the plan preview call it, and `ExecuteAbility` calls
it again on any target list a band passes in, then charges at most once and
strikes whichever targets are still legal from where the creature ended up.
`MoveToken` to the square the creature already stands on logs
`MOVEMENT SKIPPED` and returns `nil, true` without asking the engine to move.

Failed charge routes are excluded for that actor's turn, including when another
strike registration considers the same route. Failed movement records a transient
failure even when a band callback discards `ExecuteAbility`'s return value; the
move loop quarantines the failed registration and considers alternatives. A
failed minion charge cancels that member's target assignment without cancelling
other members' strikes.

Run `../dependencies/lua/bin/lua.exe tests/ai_charge_test.lua` and
`../dependencies/lua/bin/lua.exe tests/ai_advance_test.lua` from the codex root for
charge altitude, route failure, and fallback regression coverage.

### Altitude-aware targeting

Use `MonsterAI.TargetDistance(actor, target)` for creature range and adjacency
checks. It combines the engine's horizontal footprint distance with the gap
between occupied vertical squares, in native units. Absolute token altitude
includes floor elevation and mounted riders; `tileSize` supplies creature height.
Use `ai:TargetDistanceFromLoc(actor, target, loc)` for a proposed movement location.
Ordinary strikes, charge landings, squad assignments, bursts, and direct casts
check altitude; direct casts and secondary token prompts revalidate actual range.
Map-wide abilities and placed-area membership keep their existing targeting rules.

Run `../dependencies/lua/bin/lua.exe tests/ai_altitude_test.lua` for range boundaries,
creature size, theoretical movement, and direct-cast validation. The charge and
minion tests also cover targets that are vertically out of reach.

local mod = dmhub.GetModLoading()

--Encounter of the Week town: everything said and shown at the BUILT Great
--Forge -- Giddlebrick Thundlestrom's greeting the first time a player comes
--to use it, his negotiation for a crafting station, and the workshop where
--heroes craft treasures. Code: EotwForge.lua.
--
--HOW TO EDIT THIS FILE (for writers)
--
--  Each entry is:   text("an.id", [[the words]])
--
--  * Change only the words between [[ and ]]. Never change the id in quotes:
--    it is how the game finds the words.
--  * A line break inside [[ ]] is a line break on screen.
--  * Words in {braces}, like {hero} or {time}, are filled in by the game.
--    Keep them (you can move them around in the sentence).
--  * Use plain keyboard characters only: straight quotes ' and ", three dots
--    ..., a hyphen or a colon for a dash. Curly quotes, em dashes and other
--    special characters break the file.
--  * Lines starting with -- are notes for you; the game ignores them.
--  * Save, then restart the Codex to see a change.
--
--Code: UIText (DMHub Utils/UIText.lua). Checked by tests/uitext_check.lua.

local text = UIText.Define("EotwTextForgeNegotiation")

----------------------------------------------------------------------------
-- THE FIRST VISIT: Giddlebrick greets the player
----------------------------------------------------------------------------
--One of the player's heroes in town answers him. Which greeting plays
--depends on the player:
--  defender  one of their heroes helped defeat the demons at the Forge
--  builder   their heroes put 100 or more points into building it
--  stranger  neither
--Each greeting is three lines, then the hero picks what to say: push for a
--station (the negotiation starts), or leave (Giddlebrick answers and the
--player is back on the town map; next time the greeting plays again).
--The push and leave lines are also the two choices the player clicks, so
--keep them short enough to read at a glance.

--The defender.
text("forge.talk.defender.line1_npc", [[Well, if it isn't one of our town's heroes! I suppose you are here to make use of this Forge you helped build and defend then?]])
text("forge.talk.defender.line2_hero", [[I was hoping to make use of the Forge, yes.]])
text("forge.talk.defender.line3_npc", [[It's possible, it's possible. It's just that after the attack by the Demons, only some of our stations are back online. It will take a while. A while I say. So you might have to wait your turn.]])
text("forge.talk.defender.push_hero", [[Oh come now, after defending the Forge and the Town surely I can get access to one of the stations...]])
text("forge.talk.defender.leave_hero", [[Very well then. I shall return later.]])
text("forge.talk.defender.leave_npc", [[Off you go then. Just remember you will always have me as a friend at the forge.]])

--The builder.
text("forge.talk.builder.line1_npc", [[One of the Builders! Your name is written right here on this plaque now, isn't it? What can I do for you then?]])
text("forge.talk.builder.line2_hero", [[I was hoping to use the Forge to craft some items now that it's built.]])
text("forge.talk.builder.line3_npc", [[Hoping to use it? Why of course, of course, you didn't help build it just out of the goodness of your heart now did you? But did you hear what happened my friend? Demons attacked it! We are still recovering. I don't have all my crafting stations online yet. So you might just have to wait a bit...]])
text("forge.talk.builder.push_hero", [[Come now, I helped to build it, I'm sure you can find a station for me.]])
text("forge.talk.builder.leave_hero", [[All right, I can wait. I'll come back another time.]])
text("forge.talk.builder.leave_npc", [[Good, good! Patience, my friend. Your name is on that plaque for good, and the Forge isn't going anywhere either.]])

--The stranger.
text("forge.talk.stranger.line1_npc", [[Well hello there, hello there friend, I'm Giddlebrick Thundlestrom, the head of the Tinkerer's Guild. I suppose you're here looking to craft a special something?]])
text("forge.talk.stranger.line2_hero", [[I was just looking around, but now you mention it, crafting a treasure would help me a lot...]])
text("forge.talk.stranger.line3_npc", [[See, the unfortunate thing my friend is that the Forge was attacked. Attacked by Demons! Many of them. Some of your friends participated in defending it, but let's see, I don't have your name on the list. So I think you will have to wait your turn while we reorganize the Forge. Not all our crafting stations are online you see...]])
text("forge.talk.stranger.push_hero", [[Surely I can convince you?]])
text("forge.talk.stranger.leave_hero", [[I understand, thank you.]])
text("forge.talk.stranger.leave_npc", [[Please do return. We shall try to open a station for you when we have one available.]])

----------------------------------------------------------------------------
-- THE NEGOTIATION
----------------------------------------------------------------------------
--Written exactly like an Encounter of the Week negotiation (the EotW script
--reference, "Negotiation beats"), with these differences:
--  * Attitude is set by the game, whatever this says: Open for a defender,
--    Neutral for a builder, Suspicious for a stranger.
--  * What a deal does is fixed by the game, so the offers have no rules
--    ("|" lines) -- only what Giddlebrick says. The offer's line should say
--    what happens:
--      5  Yes, and   a station, and 150 points toward the first treasure
--      4  Yes        a station, and 100 points toward the first treasure
--      3  Yes, but   a station
--      2  No, but    turned away for 1 hour
--      1  No         turned away for 4 hours
--      0  No, and    turned away for a day
--  * Played by, Language and Renown are not used here.
--  * The players can take the offer on the table once it is "Yes, but" or
--    better.
--
--KNACKS: arguments that suit particular heroes, written as in a montage
--(KNACKS_REFERENCE.md in EncounterOfTheWeek has every requirement you can
--write). They are the lines starting "|" after an argument's "|Test:".
--  |Allow: <requirement>   a knack argument: it shows, in purple with the
--                          requirement and a token for each hero who meets
--                          it, only while a hero at home does, and only they
--                          can make it.
--  |Edge: <requirement>    anyone can make the argument; a hero who meets
--                          the requirement rolls with an edge.
--Requirements read like "you can make fire or you can deal fire damage",
--"you are skilled in Mechanics", "your Wealth is 2 or higher". The words
--after the colon are never shown as they are, so they can stay plain.
--
--What the players see: "Want" under his name; "Opening" is his first line.
--Every Clue is listed under "What you've noticed" from the start: a hint at
--what he cares about (motivations) or can't stand (pitfalls), never the
--answer. Each argument's title is the card the players pick; "PC" is what
--the hero says; "Appeals" is hidden. Giddlebrick's reply depends on the
--roll: Lands, Falls short, Backfires (a pitfall always Fails).
--The motivations are Greed and Discovery; the pitfalls Brag and Flirt.
--
text("forge.negotiation.script", [[
# Negotiation: Giddlebrick Thundlestrom

Pronouns: he
Attitude: Suspicious
Want: A place at the Great Forge.
Opening: We are still recovering from the attack and yet everyone wants a station! Do you think I have more of them go give out? Well I have one or two, but why should one go to you?

## Motivation: Greed
Clue: The treasure chest in the corner rarely stays closed, hinting at the wealth he guards.

## Motivation: Discovery
Clue: He is constantly examining new materials and tools, always eager to understand how they work.

## Pitfall: Brag
Clue: He often recounts his own achievements, clearly proud of his skills and past successes.

## Pitfall: Flirt
Clue: He responds to compliments with a mix of embarrassment and charm, clearly aware of his own attractiveness.

## Argument: Just a little bribe...
Appeals: Greed
PC: I have a little something for you, to show my good faith.
|Test: Presence (Persuade, Lead)
Lands: Well, well, well. A token of good faith, I see. That does make me more inclined to consider you.
Falls short: A token, you say? Hmph. That hardly sways me.
Backfires: Trying to bribe me? Hmph! That won't get you a place at my Forge.

## Argument: Help fund the Forge repairs
Appeals: Greed
PC: I want to help get the Forge back in working order. I can contribute to the repairs.
|Test: Reason (Persuade, Society)
|Edge: your Wealth is 2 or higher
Lands: Ah, a willing hand and a coin to match! That is the spirit I like to see.
Falls short: A willing hand is good, but the Forge needs more than that.
Backfires: You offer coin, but no real effort? Hmph! That won't fix the Forge.

## Argument: Show him a curious find
Appeals: Discovery
PC: I came across this curious object and thought you might find it interesting.
|Test: Reason (Magic, Mechanics)
|Edge: you can decipher writing
Lands: Ah, now that's an intriguing piece! Let me examine it closely.
Falls short: Hm. Interesting, but I can't make much of it without more context.
Backfires: Hmph! You bring me trinkets and expect me to be impressed? I have no time for this.

## Argument: Ask how the Forge works
Appeals: Discovery
PC: I'm curious about how the Forge operates. Could you explain it to me?
|Test: Intuition (Magic, Empathize)
Lands: Ah, a curious mind! Very well, let me explain the workings of the Forge to you.
Falls short: You do ask, you want to know, I see that. But I don't think you can grasp the complexity.
Backfires: Hmph! You think the workings of my Forge are for anyone to know? I won't be explaining it to you.

## Argument: Brag about your deeds
Appeals: Brag
PC: Do you understand what a renowned hero I am? I can tell you of my deeds and my valor.
Fails: Heroes? I don't need heroics. Good hard effort and engineering is what we need.

## Argument: Charm him
Appeals: Flirt
PC: This forge of yours is truly impressive. The craftsmanship is remarkable. And you, quite a handsome fellow who runs it.
Fails: I am quite immune to flattery, my friend. Unfortunately, for you.

## Argument: Aid in the repairs
Appeals: Nothing
PC: I would gladly lend my hands to aid in the repairs.
|Test: Might (Blacksmithing, Mechanics)
|Edge: you can lift great weights or you can shape stone
Lands: Excellent. Your help will make the repairs go much faster.
Falls short: Help? We don't exactly have a need for more helpers. These things just take time.
Backfires: Another blundering 'hero' around here trying to help? No thank you!

## Argument: Talk shop
Appeals: Discovery
PC: I have worked at a forge or two myself before, but this is more impressive than anything I've seen. Can you walk me through it?
|Test: Reason (Alchemy, Blacksmithing, Mechanics)
|Allow: you were an Artisan or you are skilled in Alchemy, Blacksmithing, Carpentry, Jewelry or Mechanics
Lands: Oh this I can appreciate. Let me show you the finer points of the setup.
Falls short: It is a forge, my friend. A forge I am busy fixing, not explaining.
Backfires: Worked a forge you say? Then you should know when one is too busy for us to stand around babbling about it.

## Argument: Reinforce the forge against more attacks
Appeals: Nothing
PC: Let us ward the forge so if the demons return it will be well protected.
|Test: Intuition (Magic, Religion)
|Allow: you can deal holy damage or you can perform a blessing or you can sense the supernatural
Lands: A ward? That does sound prudent. Please let us get it in place just in case the demons return.
Falls short: I doubt such a thing would prevent a demon, my friend.
Backfires: You are an expert at setting wards now? My friend, we are taking care of that quite adequately ourselves.

## Offer: No, and
I have heard enough! Out of my forge, return tomorrow perhaps.

## Offer: No
We have no station for you I am afraid. Return in a few hours and we shall see where we are at.

## Offer: No, but
Nothing right now, friend. Come back in an hour.

## Offer: Yes, but
I have found a station for you. Right back there in the corner.

## Offer: Yes
We have a station for you! The finest one with things set up to aid you on your first project.

## Offer: Yes, and
A hero like you will always have a station here! And I'll assign some gnomes to help you get started.
]])

----------------------------------------------------------------------------
-- THE WORKSHOP: the Forge's page once the player has a station
----------------------------------------------------------------------------

--The card on the Forge's page.
text("great_forge.workshop.title", [[The Workshop]])
text("great_forge.workshop.intro", [[Craft treasures within the Forge]])
text("great_forge.workshop.loading", [[Looking for Giddlebrick...]])
--Before Giddlebrick has found the player a station.
text("great_forge.workshop.no_access", [[There is no room: every station is taken, with Giddlebrick deciding who works here.]])
--The button that starts his greeting (or the negotiation). Short: a button.
text("great_forge.workshop.talk_button", [[Talk to Giddlebrick]])
text("great_forge.workshop.no_heroes_home", [[Your heroes are all out on encounters]])
--The talk went badly. {time} is the time left, e.g. 1:23:45.
text("great_forge.workshop.locked", [[There is no space for you at the forge yet. Try again in {time}.]])
text("great_forge.workshop.no_heroes", [[You have no heroes.]])
--A "Yes" or "Yes, and" deal: the first treasure the player starts gets
--{points} points (100 or 150).
text("great_forge.workshop.bonus", [[Giddlebrick's help: your first treasure has a bonus {points} Project Points.]])

--Each hero's row. {item} is the treasure's name.
text("great_forge.workshop.your_hero", [[Your hero]])
text("great_forge.workshop.loading_hero", [[Loading...]])
text("great_forge.workshop.away", [[Away with a party]])
text("great_forge.workshop.idle", [[Not crafting anything yet]])
text("great_forge.workshop.crafting", [[Crafting {item}]])
text("great_forge.workshop.finished", [[{item} is ready to collect]])
--On the progress bar: {points} of {goal} Project Points.
text("great_forge.workshop.progress", [[{points} / {goal}]])
--The row's button. Short: a button.
text("great_forge.workshop.choose_button", [[Choose Treasure]])
text("great_forge.workshop.work_button", [[Work on It]])
--After a breakthrough: one more roll that costs no Downtime Activity.
text("great_forge.workshop.free_roll_button", [[Free Roll]])
text("great_forge.workshop.collect_button", [[Collect]])
--Why the button does nothing (its tooltip).
text("great_forge.workshop.no_downtime", [[No Downtime Activities left. Take a respite at the Blue Fish Inn to earn more.]])
text("great_forge.workshop.busy", [[One moment...]])
--Right-click an unfinished treasure: the menu entry, then the confirm dialog.
--{item} is the treasure, {hero} who was crafting it, {count} the Downtime
--Activities given back (1 per 40 Project Points; leftovers give nothing).
text("great_forge.workshop.cancel_menu", [[Cancel Project]])
text("great_forge.workshop.cancel_title", [[Cancel {item}?]])
text("great_forge.workshop.cancel_refund.one", [[{hero} gets back {count} Downtime Activity. The rest of the progress is lost.]])
text("great_forge.workshop.cancel_refund.other", [[{hero} gets back {count} Downtime Activities. The rest of the progress is lost.]])
text("great_forge.workshop.cancel_no_refund", [[{hero} gets nothing back: it takes 40 Project Points to earn back a Downtime Activity.]])
text("great_forge.workshop.cancel_confirm_button", [[Cancel Project]])
text("great_forge.workshop.cancel_keep_button", [[Keep Crafting]])
text("great_forge.workshop.not_ready", [[This hero is still loading. Try again in a moment.]])
text("great_forge.workshop.offline", [[Can't reach the town right now. Try again in a moment.]])
--Named on the dice: {hero} and {item}.
text("great_forge.workshop.roll_description", [[{hero} works on {item}]])
--The crafting roll dialog, under the big number once the roll finishes the
--treasure. {natural} is the number on the dice alone, {item} the treasure.
text("great_forge.workshop.result_done", [[natural {natural} -- {item} is finished!]])
--The same when the roll was a breakthrough: its extra roll comes back to {hero}.
text("great_forge.workshop.result_done_refunded", [[natural {natural} -- {item} is finished! The breakthrough refunds a Downtime Activity to {hero}]])

--The treasure picker. {hero} is who will craft it.
text("great_forge.workshop.picker_title", [[A Treasure for {hero}]])
text("great_forge.workshop.picker_intro", [[Hover a treasure to see what it does, then pick one to craft.]])
--Shown in the empty search box.
text("great_forge.workshop.search", [[Search treasures]])
text("great_forge.workshop.picker_none", [[No treasure matches that search.]])
--Under each treasure's name: {goal} Project Points to craft it.
text("great_forge.workshop.goal", [[{goal} Project Points]])
text("great_forge.workshop.start_button", [[Start Crafting {item}]])
text("great_forge.workshop.close_tooltip", [[Close]])

--Banners across the screen. The game shows them in capitals; keep each
--subtitle to one short line. {hero}, {item} and {time} are filled in.
text("great_forge.workshop.access_banner", [[A Station at the Forge]])
text("great_forge.workshop.access_subtitle", [[Giddlebrick finds you a place at the anvils.]])
text("great_forge.workshop.access_bonus_subtitle", [[And he'll start your first treasure himself!]])
--The talk ended badly: {time} until the player may try again.
text("great_forge.workshop.refused_banner", [[Turned Away]])
text("great_forge.workshop.refused_subtitle", [[Giddlebrick will hear you out again in {time}.]])
text("great_forge.workshop.breakthrough_banner", [[Breakthrough!]])
text("great_forge.workshop.breakthrough_subtitle", [[{hero} gets a free roll.]])
text("great_forge.workshop.done_banner", [[{item} Is Finished!]])
text("great_forge.workshop.done_subtitle", [[{hero} can collect it at the Forge.]])
--The 100-point head start finished the treasure on the spot.
text("great_forge.workshop.done_bonus_subtitle", [[Giddlebrick's head start finished it on the spot, {hero}!]])
text("great_forge.workshop.collected_banner", [[{item} Collected]])
text("great_forge.workshop.collected_subtitle", [[{hero} adds it to their gear.]])
--Something failed; the reason is shown under it.
text("great_forge.workshop.error_banner", [[Something Went Wrong]])

local mod = dmhub.GetModLoading()

--The title screen: the words of the games screen and the Create New Campaign dialog
--(CodexTitlescreen.lua).
--
--HOW TO EDIT THIS FILE (for writers)
--
--  Each entry is:   text("an.id", [[the words]])
--
--  * Change only the words between [[ and ]]. Never change the id in quotes:
--    it is how the game finds the words.
--  * {name} is filled in by the game (a hero's name, a number, ...). Keep every
--    one, spelled exactly as it is; you may move it anywhere in the sentence.
--  * <b>...</b>, <i>...</i> and <color=...>...</color> are formatting. Keep
--    them, in pairs.
--  * A line break inside [[ ]] is a line break on screen.
--  * Use plain keyboard characters only: straight quotes ' and ", three dots
--    ..., a hyphen or a colon for a dash. Curly quotes, em dashes and other
--    special characters break the file.
--  * Lines starting with -- are notes for you; the game ignores them.
--
--Code: UIText (DMHub Utils/UIText.lua). Checked by tests/uitext_check.lua.

local text = UIText.Define("CodexTitlescreenText")

----------------------------------------------------------------------------
-- CREATE NEW CAMPAIGN (Crows)
----------------------------------------------------------------------------

--WRITE: Crows only. The description a new Crows campaign starts with, shown under its name on the Campaigns page; the Ref can change it after. 1 sentence.
text("titlescreen.crows.newCampaignDescription", [[CROWS_CAMPAIGN_DESCRIPTION]])

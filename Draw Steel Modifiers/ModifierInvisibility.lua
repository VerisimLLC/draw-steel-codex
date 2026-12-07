local mod = dmhub.GetModLoading()

CharacterModifier.RegisterType('invisibility', "Invisibility")

CharacterModifier.TypeInfo.invisibility = {
    init = function(modifier)
    end,

    onTokenRefresh = function(modifier, creature, token)
        -- Invisible creatures always have concealment from other creatures,
        -- unless they are immune to the Concealment condition.
        if creature:IsImmuneToConcealment() then
            return
        end
        creature._tmp_concealed = true
        --stamp the update so the next modifier-list rebuild, which runs before
        --OnTokenRefresh, still counts invisibility toward "Concealed" when
        --evaluating filterConditions. See creature:GetActiveModifiers.
        creature._tmp_concealedInvisibleUpdate = dmhub.ngameupdate
    end,

    --where the invisibility comes from (Magic, Psionic, ...); none = the
    --containing ongoing effect's keywords, else mundane. Read by
    --creature:HasConcealmentIgnoringSupernatural.
    createEditor = function(modifier, element)
        element.children = {
            gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    text = "Concealment Keywords:",
                    classes = {"formLabel"},
                },
                CharacterModifier.CreateKeywordSetEditor{
                    get = function()
                        return modifier:try_get("concealmentKeywords")
                    end,
                    set = function(keywords)
                        modifier.concealmentKeywords = keywords
                        element:FireEvent("refreshModifier")
                    end,
                },
            },
        }
    end,

}
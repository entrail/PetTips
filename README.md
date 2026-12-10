# PetTips

**What can your pet learn — right now, later, and from which beast (or
grimoire)?**

PetTips is a hunter **and warlock** addon for WoW Classic Era / Hardcore,
TBC Classic (Anniversary) **and WoW: Forever** — the right data loads
automatically per client.

For **hunters** it merges BOTH ways of learning pet abilities — **pet
trainers** (for money) and **taming wild beasts** (learn the skill, teach
it to every future pet) — into one WhatsTraining-style list inside your
spellbook, and tells you exactly which mobs to tame for the rest.

For **warlocks** the same list covers your demons: every **grimoire** your
Imp, Voidwalker, Succubus and Felhunter — and on TBC your Felguard — can
learn, with price and required level, plus tooltip hints on the grimoires
themselves so you never buy a rank your demon already knows.

## The training list

A tab on the spellbook (right edge, in the Spellbook AND the Pet view —
also with no pet out) opens a dark, searchable list of every ability rank
for your current pet, grouped by what is actionable:

- **Available now** — you know it, your pet meets the level, the points
  are there. The highest affordable rank per ability, no bait entries
  that a better rank would replace.
- **From your current pet** — your freshly tamed pet knows a rank YOU
  don't: let it use the ability and you learn to teach it. Never lose
  track of why you tamed that boar.
- **Needs pet level / points** — known, but the pet has to catch up.
- **Not learned by you yet** — tagged **(trainer)** or **(taming)** so you
  always know your errand.
- **Known by pet** rounds it off as a gray reference section, and a
  **family selector** in the first row browses any other pet family —
  planning your next tame included ("usable by" info in every tooltip).

Every row shows **"5 TP | Level 8"**, color-coded: white when your pet
qualifies, orange while only you do, red when neither. Filter buttons
narrow the list to taming or trainer sources; the search box filters by
name.

## Warlocks: demon training

On a warlock the same tab lists your demons' abilities instead. Classic
demon trainers are **vendors** — every trainable rank is a grimoire item —
so the sections become:

- **Available now** — the highest rank per ability you can buy at your
  level (lower ranks a better one would replace are skipped — no wasted
  gold), with the grimoire price, red while you can't afford it. A total
  ("Grimoires to buy") shows what the next trainer visit costs.
- **Needs your level** — everything later, tagged **(grimoire)** or
  **(with the demon)** for the ranks a demon simply comes with.
- **Known by pet** — what the demon already knows.

The family selector browses your other demons; rank tooltips name the
exact grimoire and price. And when you hover a grimoire anywhere — at the
demon trainer, in your bags, in chat links — PetTips says whether your
demon **already knows** that rank (green), **still needs** it (red), or
has a **higher rank** already (gray).

## Which mob teaches this?

Hover any taming rank — in the list or the optional Beast Training side
panel — and the tooltip lists the tameable beasts that know it, with zone
and level range. **Mobs in the zone you are standing in are green and
always sorted to the top.** Trainer ranks show their exact gold cost
instead.

## Beasts tell you what they teach

The tooltip of every tameable beast that knows a trainable ability lists
it directly: **green** if you already know how to teach it, **red** if it
is new — one glance answers "is this tame worth it?".

## Where do they spawn? (world map)

Hunters get a button on the world map that shows **where the beasts
spawn** that teach the taming ranks you track. Right-click it to choose:
a single rank, or **all ranks of an ability you have not learned yet**
(e.g. every Bite rank you still miss - learned ones drop out by
themselves). Ranks you already know stay listed and marked, so you can
still track them when you go taming with a friend. The taming ranks in
the training list have a small map button too.

- Markers on top of colored areas by default (markers only or areas
  only in the menu). Markers that would overlap merge into one - zoom
  in to split them.
- Hover a mark: the beast's name, its level range (**red** when you are
  too low to tame it) and what it teaches.
- Left-click the map button to show or hide all marks at once.
- Nothing is tracked until you choose.

**Needs the QuestieDB addon.** PetTips ships no spawn data of its own -
the positions come from **QuestieDB**, the database of Questie by the
Questie team. Install QuestieDB to use the map; without it the buttons
stay gray and tell you so.

## Always in sync

What you can already teach is read from the game itself: opening Beast
Training (or a pet trainer) syncs the addon's cache, and skills learned
from a tamed pet are picked up the moment the game announces them. On the
very first run a small panel docked to the spellbook offers a one-click
**Beast Training button** for that initial sync — until it happened, the
list says so honestly instead of guessing. On a warlock, each demon's
known ranks are recorded while it is summoned — summon a demon once and
the addon remembers its books forever (and it never warns about demons
you cannot even summon yet).

## Configuration

Settings -> Options -> AddOns -> PetTips, or simply `/pettips`:

- **Enable training list** — the spellbook tab and list.
- **Show abilities known by pet** — the gray reference section.
- **Show missing-ranks panel at Beast Training** — docks a "what's still
  missing" panel to the trainer window (default off).
- **Beast tooltips** — the teach-lines on enemy beasts.
- **Grimoire tooltip hints** — the known/missing lines on grimoire items
  (warlock).
- **Teaching mobs listed per ability** — 3-25 tooltip lines before
  "+N more" (in-zone mobs are never hidden by the cap).
- **Show beast spawns on the world map** — the map button and the
  list's map buttons (hunters; needs QuestieDB).

## Data & compatibility

- Complete catalogue per game version, compiled from the game client's
  own data, Petopia and the original trainer lists, cross-checked
  against each other — with training point costs, level requirements
  and prices:
  - **Classic Era**: 21 hunter abilities, 106 ranks, 297 teaching
    beasts; 16 demon abilities, 63 ranks, 59 grimoires.
  - **TBC Anniversary**: 27 hunter abilities, 137 ranks, 363 teaching
    beasts (including the new Outland families up to the Warp Stalker's
    Warp); 21 demon abilities, 87 ranks, 83 grimoires including every
    Felguard book.
  - **WoW: Forever**: 31 hunter abilities, 153 ranks (incl. Fox and the
    new family specials), 468 teaching beasts — 172 confirmed in game,
    the rest marked with a gray **?** until confirmed.
- Runs on **Classic Era 1.15** (including Hardcore and Anniversary
  realms), **TBC Classic Anniversary 2.5** and **WoW: Forever 1.60** from
  one codebase — the right data loads automatically per client. On
  Forever the list docks into the new spellbook as its own tab, and a
  tame collector records what every beast you tame teaches
  (`/pettips tamelog`).
- Plays nice with **WhatsTraining**: the tabs share the spellbook edge
  without overlapping, and opening one view closes the other.
- Hunter- and warlock-only by design — completely inert on other classes.
- Ability, family and zone matching is ID-based and works on every client
  language — zone names display localized and the in-zone highlight works
  on all locales. Mob names are localized live from the game server and
  remembered; until a name's first reply arrives it shows in English.

## Limitations & Roadmap

- The addon's own labels and messages are translated for **German,
  French, Spanish (EU and Latin America) and Brazilian Portuguese**;
  other locales see English. Corrections from native speakers are very
  welcome!
- **Clickable mob browser** (a window per ability instead of the tooltip
  list) is planned; the data is already in place.
- The Beast Training window only reveals ranks for your current pet's
  family, so the known-ranks cache completes over a few visits with
  different pets — everything else self-corrects as you play.

Found a mob that doesn't teach what we claim, or a missing beast? Please
report it with the mob and ability — the data is generated and easy to
fix.

---

Enjoying PetTips? You can support development on
[PayPal](https://paypal.me/adrianh91) — never expected, always
appreciated.

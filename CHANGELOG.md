## v0.2.6 – 2026-12-02

### Added
- **Shared ways guide your route:** with "Use shared ways" on, ways reported by at least two other characters fill the gaps between your own ways – the route line and the arrow follow them like your own. Your own ways come first; reports can be wrong. When a zone has too many shared ways, some are left out and the run window says "Some shared ways left out." Off: Options › Sharing › Use shared ways.
- **Your ridden ways, shared:** with Sync and the public channel on, Gathercraft sends the ways you rode on earlier days into the public sync channel – never today's ways, never to your guild. At most three short messages a minute and 4,800 steps of 25 yards a day. Your character is visible in the channel while it sends, and a pseudonymous sender code is stored with your ways. Before a character sends for the first time, it tells you once in chat; sending starts 10 minutes later. Off: Options › Sharing › Share ridden ways.
- **Routes around steep slopes and deep water (estimated):** where no ridden or shared way leads to your target, Gathercraft looks for an estimated way around the terrain. It is drawn faint; the maps, the arrow and the progress follow it. The terrain data was taken offline from the game client (see README and NOTICE); bridges and buildings are not in it yet. Option: Options › Rares & prices › Farm runs › "Route around terrain (estimated)".
- **You see where the way is a guess:** the part of the way to your current target that is only estimated is drawn faint on the world map and the minimap. When most of the way is estimated, the run window says "Way to the current target is mostly estimated." and the chat asks once per zone and session whether you'd like to ride there and donate your ways (off: Options › Sharing › Donation hint in chat).
- **Skip leaves out the whole spot:** Skip now leaves out the target together with the other spawn points within 30 yards of it (or within your arrive distance, if that is larger) for 5 minutes, in Smart and in Loop runs. Spots you saw up on your minimap in the last 3 minutes stay in your route. Chat says how many went.
- **A switch for the nodes on the world map:** a key (Key Bindings › AddOns › Gathercraft: "Show / hide nodes on the world map"), a small button at the top right of the world map (click: on/off, right-click: the options) and `/gcr worldpins [on|off]`. The minimap stays as it is.
- **/gcr ways:** your own ways, the steps sent today, the shared ways taken in, and why sending waits, if it does. `/gcr ways ping` sends one test message to the public channel (once a minute); `/gcr ways clear` deletes the ways taken in from others.

### Changed
- **The world map opens without a long freeze:** it holds node pins only for the map it shows and builds them in small portions right after it opens. After you switch a filter, the first opening already shows every pin; switching chests off with the map open takes them all away at once.
- **Less work while you ride with the world map open:** pins change their look only when it really changes, each pin is a single frame again, and with "Whole route" the round of a loop run stays on the map while you ride along it, instead of being drawn anew at every node.
- **"Route line shows" is "Next 10 points" by default now**, also for loops. If you chose it yourself, your choice stays.
- **Close to the target** (under 50 yards) an estimated line turns normal at once.
- **The arrow** points straight at the node only when no bend is left between you and it.
- **The terrain loader and the way work share their time** – no noticeable hitches while they work.
- **Spots from guild and friends arrive with less work**, also right after you enter a new zone.
- **The sync channel is joined reliably after login**, also when it shows up late, and shared ways from it arrive.
- **Shared ways arrive from senders without a realm too.**
- **Sending your ways no longer hangs on passes left open from the day before.**
- **Every zone gets its turn:** the zones with ways to send take turns, the one that has waited longest first.
- **Less load with "Whole route" on the open world map:** zoomed out, the line has fewer dots (still the same route); it is put on the map in small portions, and the part from you to the next node is drawn anew only when it really changes.
- **Sharing page:** "Share ridden ways" and "Use shared ways" next to the ways donation; the hints under "Share nodes with other players" and "Record the paths I ride" say what is shared now.
- **Every language:** all new texts are translated into all ten languages; a few long texts are shorter so they fit.
- **/gcr perf on** also times the sharing of ways, the terrain loader and the world map pins (with the library's work for them).

## v0.2.9 – unreleased

### Added
- **/gcr sync shows your send budget:** a new line tells you how much of your sending room is in use, how many answers were skipped or shortened for it, and how often a send had to wait.

### Changed
- **Node sharing keeps to a pace other players' addons accept:** every Gathercraft takes only so many nodes from one player in a short time and turns the rest away. Gathercraft now counts what it sends. An answer may be skipped or shortened when sending room is low. Queued packets can wait. The budget line counts these separately. The count is kept across a /reload.
- **Answers to a zone question are sized for the asker:** while the channel is busy with questions for several zones, an answer brings what the asker can take in and can leave room for other zones.
- **A zone's nodes are asked for again when few players answered:** the question is repeated sooner, a few times at most, instead of waiting out the usual pause between questions.
- **Guild and channel:** when a guild member asks in the guild, the answer goes to the guild. Players outside the guild who asked in the public channel still get their answer there.
- **Nodes overheard for other zones keep to a share of their own:** unconfirmed nodes you hear for zones you neither are in nor asked for have their own limit per player, so they no longer use up the room for the zones you asked for. If the target zone still has room, a new report can replace that player's oldest overheard report. When the zone is full, the new report may be turned away instead, so that what other players reported and confirmed is kept.
- **The minimap's route line stays when you open or close the world map:** it is no longer drawn anew each time. Where it has to be drawn, it is drawn in portions over several frames, and so are the world map's dots of the dot styles. /gcr perf on counts every frame of this work and names the costliest one.
- **With the goal Skill-ups the route leaves out nodes that give no skill-ups:** if you chose Skill-ups as the route goal, nodes that no longer raise your skill are not on the route. When none of the nodes gives a skill-up, the route goes by gold instead of stopping. The goal Auto still takes such nodes when they are right on the way.
- **The fishing window closes when you put the pole away:** it no longer stays until you have not cast for a few minutes. Your catch is kept, and the window comes back with your next cast. The first time it opens, a chat line says where to turn it off.
- **Recipe materials after Blizzard's hotfixes:** many Tailoring, Leatherworking, Blacksmithing, Enchanting and Engineering recipes need fewer materials, and so do a number of Alchemy elixirs, potions and flasks. The recipe data is brought up to date as well: new recipes, and some changed skill requirements and skill-up colours.
- **Every language:** the new line of /gcr sync is translated into all ten languages.

### Fixed
- **No wide bow just before your target:** the way shown to your next node could lead past it in a wide bow when the node was close. A way that is much longer than the straight distance is now dropped while you follow it. Gathercraft then looks for a shorter way or shows the straight line.

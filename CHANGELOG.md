## v0.2.7 – 2026-12-04

### Added
- **Your ways are shared smartly:** with "Use shared ways" on, the ways nobody else has reported yet go out first. Ways that two other characters have already reported are held back and follow once the others are sent. Nothing is left out, and the limits stay as they are: at most three short messages a minute and 4,800 steps a day. `/gcr ways` shows how many steps went first, how many were held back and sent later, and how many still wait.
- **/gcr ways tells you more:** the limit next to your own ways ("Own ways: 29400 of at most 60000"), and after a send the game refused, how many sends failed this session and the game's last answer.

### Changed
- **Room for twice as many of your own ways:** 60,000 path pieces instead of 30,000 (8,000 a zone, as before). When a limit is reached, the tenth used longest ago is deleted as before – and now a chat line tells you.
- **No ways are sent in instances and battlegrounds.** Sending waits there and goes on outside; `/gcr ways` says so. Before, three sends failed there and sending paused for 10 minutes.
- **Fewer double pins from the Questie data:** a spot from the Questie data is no longer loaded when a node of the same kind – your own, a shared one, one that came with the addon or another Questie spot – lies within 10 yards of it. Fewer pins on the map, and the world map opens faster.
- **Every language:** the new texts are translated into all ten languages.

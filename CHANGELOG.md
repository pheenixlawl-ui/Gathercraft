## v0.2.9 – unreleased

### Added
- **/gcr sync shows your send budget:** a new line tells you how much of your sending room is in use, and how often an answer waited or was shortened for it.

### Changed
- **Node sharing keeps to a pace other players' addons accept:** every Gathercraft takes only so many nodes from one player in a short time and turns the rest away. Gathercraft now counts what it sends, and an answer waits or is shortened instead of sending nodes that would be turned away. The count is kept across a /reload.
- **Answers to a zone question are sized for the asker:** while the channel is busy with questions for several zones, an answer brings what the asker can take in and leaves room for the next zone.
- **A zone's nodes are asked for again when few players answered:** the question is repeated sooner, a few times at most, instead of waiting out the usual pause between questions.
- **Guild and channel:** when a guild member asks in the guild, the answer goes to the guild. Players outside the guild who asked in the public channel still get their answer there.
- **Nodes overheard for other zones keep to a share of their own:** unconfirmed nodes you hear for zones you neither are in nor asked for have their own limit per player, so they no longer use up the room for the zones you asked for. When that share is full, the same player's oldest overheard node makes room.
- **Every language:** the new line of /gcr sync is translated into all ten languages.

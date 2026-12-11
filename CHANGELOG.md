## v0.2.8 – 2026-12-11

### Added
- **Your route is a line on the world map:** a farm run's route and the way to your next node are drawn as a line instead of a row of dots. Choose its width under Options › Farm runs › Route line: Thin line, Line or Thick line. The styles Dots, Fine dots and Big dots show dots as before, and the minimap shows the route as before.
- **/gcr perf on shows where a route's new plan takes its time:** for one minute it notes each new plan of your farm run by what caused it – the start, an arrival, a harvest, a skip and so on: how many spawn points, the time to reckon it and to draw the line, the calls into the map library, the improvement in the frames after it, and the costliest frame. A Loop round's size reckoned anew and a route preview have entries of their own. The result comes as one line to copy. While it is off, none of this runs.
- **/gcr ways tells you about the limits:** how many shared ways only one character reported, how many of the shared ways you have yourself, and how many were pushed out or not stored at the limits.

### Changed
- **Room for twice as many shared ways:** 60,000 path pieces from other players instead of 30,000 (8,000 a zone, as before).
- **At the limits, ways you have yourself go first:** when a limit is reached and a new shared way comes in, a shared piece you have ridden yourself is pushed out before one that only another character reported. As before, ways reported by two or more characters are not pushed out.
- **The order in which shared ways make room:** When the shared store is full, pieces you've ridden yourself make room first, with older pieces first within each group. For pieces in the same group from the same day, the zone with more single-reported pieces makes room first. Previously, the lower-numbered zone made room first when the days were tied.
- **Every language:** the new text of /gcr ways is translated into all ten languages. The line of /gcr perf on is in English, as before.

### Fixed
- **A price scan no longer ends without a word when you close the auction house:** the scan that starts when you open the auction house said nothing when the window was closed before it was through - your prices stayed old, and the server's 15 minutes were used up. Chat now says so and names the wait. A scan also no longer gives up after 90 seconds: it waits for the server's list as long as the auction house is open, says in chat that it waits, and ends after five minutes without an answer. When at least half the list was read, its prices are used for items whose price is not fresh. A long scan shows its per cent on the Scan tab and now and then in chat, and /gcr prices names the last scan with its result and its times.

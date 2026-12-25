# Riding the Grand Prix circuits

Open **Ride setup → Worlds → Grand Prix**. Choose **2026**, **Historic** or **All**, then type a venue, country or season. A search for `1961` includes a layout used in 1955–1956 and 1960–1961. A dot marks the lap line on the north-up diagrams in the native app. The year in the ride title is the last championship season that used that layout.

The collection covers **160 layouts at 78 World Championship venues** from 1950 through the [2026 season](https://www.formula1.com/en/racing/2026). It includes the Indianapolis 500 rounds that counted toward the championship. Test sessions, proposed tracks and races outside the championship are outside the roster. The season ranges reflect races at that layout, including gaps and returns. Separate resurfacing projects and minor timing-line changes can share a layout.

| Try this ride | Lap | What to look for |
|---|---:|---|
| Monza · Combined, 1961 | 10.000 km | The road section crosses under the high-speed loop |
| Monza, 2026 | 5.793 km | Tricolour kerbs through the chicanes |
| Monaco, 2026 | 3.337 km | The harbour tunnel and tight streets |
| Suzuka, 2026 | 5.807 km | The second half of the lap crosses above the first |
| Spa-Francorchamps, 1970 | 14.100 km | The long public-road course |
| Spa-Francorchamps, 2026 | 7.004 km | The shorter return through the hills |

## Riding and timing

- Ride as many laps as you like. Courses have no motor traffic. The same geometry drives the bike, camera, trainer grade, profile and lap line. There is a 200 m sprint from 250 to 450 m on every layout.
- Each configuration has its own stable ID for ghosts, personal bests, saved rides, Companion and multiplayer. Choose the same configuration to meet friends. Riding across the line after a mid-lap join starts your first full timed lap.
- Portable clients download one scene for the selected layout and can replay a complete lap without a trainer. The road is split into sections of up to 100 m. The renderer includes nearby sections across hairpins, infields and bridges.

## Banked corners

The riding line stays at the published lap distance. The surface and neighbouring riders rise towards the high edge. Smooth transitions approximate the cambers at [Monza’s combined circuit](https://www.formula1.com/es-ES/latest/article/high-risk-high-interest-a-brief-history-of-italian-banking.6L8HuEEFfOmwpMc5Y555VJ), [the AVUS north turn](https://www.motorsportmagazine.com/articles/single-seaters/f1/f1-history-tragic-1959-german-grand-prix-avus/), [Indianapolis](https://www.indianapolismotorspeedway.com/news-multimedia/news/2019/03/01/felix-rosenqvist-indy-500-ganassi-rookie-2019) and [the modern Zandvoort turns 3 and 14](https://www.formula1.com/fr-FR/latest/article/need-to-know-the-most-important-facts-stats-trivia-2024-dutch-grand-prix.46jwdtosESI4DESaTcyo5w). The gradient along the riding line drives trainer resistance.

## Sources and limits

The racing line, scenery and gradient are low-poly interpretations. The lap clock uses the published distance for the last race on the configuration. Curves are interpolated from centreline samples. The distance between two mapped points can differ from the distance on the clock, particularly on historical diagrams.

- [F1DB](https://github.com/f1db/f1db) supplies championship history and lap lengths. The lines adapt [julesr0y's circuit diagrams](https://github.com/julesr0y/f1-circuits-svg), [Tomislav Bacinger's geographic circuits](https://github.com/bacinger/f1-circuits) and [OpenStreetMap](https://www.openstreetmap.org/copyright). See the [layout credits, data license and conversion notes](Resources/GrandPrix/Layouts-LICENSE.md).
- 151 layouts were matched to geographic coordinates. The [surroundings database](Resources/GrandPrix/surroundings.json) uses present-day OpenStreetMap features and filtered Mapzen terrain. Historic configurations can have modern buildings. Footprints, heights and ground cover depend on what was mapped. Some features are simplified or omitted for clearance. See [surroundings credits and elevation adjustments](Resources/GrandPrix/Surroundings-LICENSE.md).
- Nine layouts use reconstructed surroundings and terrain throughout. These are AVUS, the second Brands Hatch layout, Bremgarten, Caesars Palace, original Kyalami, Monsanto, Nivelles, Riverside and Sebring.
- Landmarks, pit bays, stands, spectators, signage, road widths, racing kerbs, barriers and runoff use original models or procedural details. Landmark placement uses approximate stations along each course. Kerb positions follow the turn geometry, with venue-specific colours. The models do not establish the exact placement of every structure or reflect every change from season to season.

## Maintaining the roster

The source data is in [Resources/GrandPrix](Resources/GrandPrix). Keep layout IDs stable. Run `python3 scripts/grand-prix-catalog.py` after revising the source layouts to regenerate the Go lap table and Companion diagrams. The `--check` option compares both files against the source. Keep world counts and package allowlists in sync when adding courses.

Run these checks in a managed worktree. The dev build and portable exporter enter the shared queue automatically.

```sh
python3 scripts/grand-prix-catalog.py --check
scripts/heavy -- swift test --filter GrandPrix
scripts/build.sh --dev
scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --grand-prix-previews dist/grand-prix
scripts/ride-lab.sh all
scripts/heavy -- node scripts/ride-session-tests.mjs
scripts/heavy -- node scripts/tests/grand-prix-clearance.mjs
RIDE_FULL_LAP=1 scripts/heavy -- node scripts/ride-lab-smoke.cjs
```

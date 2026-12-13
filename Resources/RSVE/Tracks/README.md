# RSVE club courses

The six past rides in [RSVE’s archive](https://rsve.finn.wtf/rides) as of 13 December 2026 yield five distinct courses. Each GPX contains a single rideable line with latitude, longitude and elevation only. The files omit original filenames, event IDs, riders, times, activities and telemetry.

| Archive date | App course | Source |
| --- | --- | --- |
| 6 Dec | Nikolausfahrt | Continuous part of the shared recording. The planned route was a different ride. |
| 28 Nov and 22 Nov | Norden Hausrunde | Both events used the same GPX plan. The 22 Nov recording follows this course and has a long break. |
| 15 Nov | Deichrundfahrt | The Süderelbe plan has the full course and elevation profile. |
| 8 Nov | Sonntagsrunde · 50 km | Shared recording. Follows much of Hausrunde with a distinct detour. |
| 17 Oct | Sonntagsrunde · 100 km | Shared recording. |

The shared recordings contain relatively sparse fixes. The October route crosses four segment breaks of 80–145 m. For Nikolausfahrt, the published section joins segments 1, 3 and 4 across two short gaps of 73 and 140 m. Two isolated traces measuring 9 and 175 m were excluded. These joins are comparable to the source point spacing. Bends between fixes are approximate.

The plans retain their GPX elevations. The shared recordings use bilinearly interpolated [Mapzen Terrain Tiles](https://registry.opendata.aws/terrain-tiles/) at zoom 12, sampled on 13 December 2026. Europe terrain data produced using Copernicus data and information funded by the European Union – EU-DEM layers. See [terrain attribution](https://github.com/tilezen/joerd/blob/master/docs/attribution.md).

## Rebuilding the resources

Use Python 3.9+, Pillow and curl. Save the six authorized club exports **outside the repository** as YYYY-MM-DD.gpx, using 2026 for each row above. Use the original planned GPX for both November Hausrunde events and Deichrundfahrt, and the shared course GPX for the other three events. From the repository root, run

```sh
python3 scripts/rsve-tracks.py /path/to/exports
scripts/heavy -- swift test --filter PremadeTracksTests
```

This optional maintenance step requests terrain tiles by tile ID only. Review any changes to geometry or heights before committing. Route IDs depend on both, so a change can affect saved route references. The app reads the resulting GPX files offline.

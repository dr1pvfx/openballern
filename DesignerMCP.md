# Garage designer through MCP

Open **Garage** with **G** or the bike designer with **B**. Leave it open and look for **MCP ready**. The six design tools share the game's `openballern` stdio server with the optional [AI Trainer](README.md#optional-ai-trainer). They work with coaching disabled and with no active ride. A connected client needs to refresh its tool list after updating the app.

Try asking the client to “Preview Aurora with a mint frame, matching cuffs and a number 27 jersey. Show me the back and the bike. Leave it as a draft.” The Garage follows edits live. Choose **Save kit** in the game or ask to equip once you like the result.

## Tools

| Name | Arguments | Result |
| --- | --- | --- |
| `designer_catalog` | Optional `section` of `jersey`, `rider` or `bike` | Editable keys, labels, groups, types, choices, level information and preset names |
| `designer_read` | None | Current `session_id`, `revision`, `values`, `level`, `requiredLevel`, `unlocked` and `equipped` |
| `designer_patch` | Current guard plus `preset`, `changes` or both | Updated unsaved draft, with the supplied changes taking precedence |
| `designer_preview` | Current guard plus `view` of `jersey`, `rider` or `bike` | Current draft and an inline PNG of the requested view |
| `designer_reset` | Current guard | Restores the most recently equipped kit |
| `designer_equip` | Current guard | Validates and saves the draft to the current local rider |

The guard consists of `session_id` and integer `revision` from the last successful draft response. Read again if a manual edit, another tool or a reopened Garage has changed either value. Review the current design before reapplying an edit that failed. If the client timed out while saving, first check `equipped` with `designer_read`.

A preset can be `Apex`, `Aurora` or `Sunset`. Patches may mix fields from any sections. All edits in one call succeed or fail together. Changes preview level-locked items, and equipping enforces the current level. Reset discards unsaved kit changes, including manual edits made before the latest read. Profile measurements are separate. A preview uses the saved rider fit. MCP can style the build but cannot read or save numerical body data, age or sex. Only the app's local profile controls can commit a pending body edit.

## Example request

Read the draft first. Replace the illustrative session and revision below with its current values.

```json
{
  "jsonrpc": "2.0",
  "id": 8,
  "method": "tools/call",
  "params": {
    "name": "designer_patch",
    "arguments": {
      "session_id": "62BDE695-51E4-4247-A236-092BB02B11A7",
      "revision": 0,
      "preset": "Aurora",
      "changes": {
        "clubBike": "brff",
        "frameColor": "#4EEDCF",
        "cuffColor": "#4EEDCF",
        "jerseyNumber": "27",
        "jerseyLogo": "Bolt",
        "hair": "Crop"
      }
    }
  }
}
```

All change values are strings, including numbers printed on the jersey. Use a catalog option exactly as returned, a six-digit `#RRGGBB` color or short single-line text for a text field. An empty string resets an individual field. Clearing `frameColor` reveals the underlying frame paint. Changing the club bike selects its stock configuration before applying any specific components in that patch.

Use `rimName` for both rims, or set `frontRimName` and `rearRimName` individually. `groupsetName` covers the crank and rear derailleur. `crankName` and `derailleurName` take priority on their own parts. `tyreName` and `hubName` add lettering to both wheels.

Logo fields accept named symbols or an original one-bit mask. Prefix the standard base64 encoding of exactly 128 bytes with `mask:`. A mask is 32 rows of 32 pixels from top to bottom. Within each row start at the left, taking the most significant bit first in each byte. A set bit receives ink. File paths and URLs cannot import logos.

Equipping a bike, tyres, wheels, bars or accessories can affect the [road speed model](README.md#road-speed) on the next ride. The active ride keeps its starting setup. Rider calibration values stay local and outside the designer catalogue.

The `hubs` field changes the hub design. Patch `{"hubs":"Echoforge 108"}` or reset to stock with `{"hubs":""}`. Hub choice has no effect on [ride alerts](README.md#ride-alerts).

## Measured custom bikes

For a custom outdoor frame, a measurement record can take the place of the optional top tube decal. For example, patch `{"topTubeName":"@40mm/170mm/9200g"}` for 40 mm tyres, 170 mm cranks and a complete 9.2 kg bike. Use whole millimetres (23–55 and 145–175 respectively) and whole grams (4000–60000). The exact format, including the leading `@`, units and separators, is required. Other text stays a decal. Catalogue bikes, bonus bikes, the small children's bike and the indoor bike keep their original fit.

The tyre choice still sets tread and sidewall. Actual width sets the wheel geometry and enters the road model. Crank length sets the pedal circle for the bike and rider. The measured weight includes accessories. A manual bike weight under Speed → Calibration still takes priority.

The record stays with the saved Look and private Companion kit. Current native clients hide it on the frame and omit it from shared designs. Older clients and the website may show it as lettering and use stock dimensions. Clear `topTubeName`, reset **Bike fit** under Decals, or select a different frame to return to estimated values.

## Privacy and lifecycle

A design call reaches the live Garage through a local [Core Foundation message port](https://developer.apple.com/documentation/corefoundation/cfmessageport). Only a random endpoint identifier goes into the private `~/Library/Caches/OpenZwift/Designer` directory. Closing the Garage invalidates its listener and removes the identifier. A process exit also destroys its listener. Drafts and PNGs travel in memory. The bridge opens no network listener, takes no screenshots and never accepts a path to load or save a design.

The MCP client can receive personalized kit text, logo masks, level and rendered images. Its own handling of those tool results applies. Design calls have no access to the ride mailbox, account tokens or Bluetooth control. The separate coaching tools keep their existing opt-in requirements.

Each tool returns JSON in text and structured form. Preview adds a [standard MCP image block](https://modelcontextprotocol.io/specification/2025-11-25/server/tools#image-content) with MIME type `image/png`. Requests are limited to 32 KiB and previews to 6 MiB of PNG data.

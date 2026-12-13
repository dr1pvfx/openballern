# Hardware support through MCP

Openballern's local MCP server includes tools for pairing help and support tickets. Register it with `./scripts/install-coach.sh` from a source checkout, or start the development app executable with `--mcp` as a stdio server in any compatible MCP client. Start a fresh assistant chat after replacing the server binary so the client discovers its new tools.

1. Ask your assistant to help connect your device. Share the manufacturer, exact model, firmware if known, and what happens when you try to connect. The assistant can check the app's supported Bluetooth services and guide you through normal pairing.
2. Before starting a ride, open **Devices → Hardware Support**. For Bluetooth devices, ask the assistant to scan or click **Scan Bluetooth**. Wake your device and click **Inspect** beside it. Disconnect it from normal pairing first if it is already connected in openballern.
3. If useful for diagnosing the device, enable **Include short Bluetooth notification samples** before inspecting. When prompted, pedal or press the device controls. The app captures up to three short notifications per eligible characteristic for up to eight characteristics. The assistant can read the diagnostic result in the current panel.
4. Ask the assistant to prepare a support ticket. For USB, ANT+ or other transports, the assistant can prepare a ticket from your observations. Review the package in the app.
5. Ask the assistant to submit the ticket. Verify the destination and package, then click **Upload ticket**. The app and assistant both show the ticket ID after the server accepts it. Retry from the same review if the request is interrupted.

Diagnostics include advertised Bluetooth service UUIDs, a Bluetooth manufacturer company code when provided, the connection result, discovered GATT UUIDs and characteristic properties. MCP replies and packages omit the scan list and system-assigned peripheral IDs. Opt-in samples can contain live sensor values or device-specific vendor data. The ticket also contains the model, notes, firmware if supplied, and app and macOS versions. Review it for sensitive information before uploading it. Closing the panel discards the local diagnostic session.

The diagnostic connection discovers services and can subscribe to eligible notifications. Pair through the normal Devices list to use supported hardware. Tickets give maintainers data to investigate device integrations for future versions.

| Tool | Purpose |
| --- | --- |
| `hardware_guide` | Read supported protocols, pairing instructions and the reporting workflow. |
| `hardware_scan` | Scan for devices in the open Hardware Support panel. The rider picks their device in the app. |
| `hardware_status` | Read scan progress, selected device diagnostics, the ticket draft or the upload receipt. |
| `hardware_prepare` | Draft a local ticket with `transport`, `model`, `notes` and optional `firmware`. |
| `hardware_submit` | Request in-app review for a `ticket_id` after the rider asks to upload. Upload begins when the rider clicks the app button. |

Tickets go to the server selected in Online. An offline rider can submit with a temporary guest session, with online riding still disabled. Server maintainers can retrieve the full ticket from the [private intake database](Server/README.md#hardware-support-tickets).

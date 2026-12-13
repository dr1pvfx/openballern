# Fine-tune virtual shifting

Pair a Bluetooth FTMS trainer, then open **Devices → Fine-tune shifting** before starting a ride. The paired shifter or the on-screen buttons can run the test. A saved profile applies to that trainer in free-shifting rides and supplies the load settings in place of the basic resistance choice. Select **Use standard shifting** to switch back. Gear 1 always requests the trainer's easy unload command.

## Run a test

Warm up at an easy load. Start level, choose a comfortable starting gear and aim for a repeatable effort near 90 rpm. Around 75% of your FTP is a starting point if it feels comfortable. Wait for **Ready**, shift one gear and hold your cadence for the next measurement. Rate the shift, then repeat in the opposite direction. Try a short incline once the flat shifts feel right.

Each trial records the two gear numbers, test slope, requested loads, before and after power and cadence, time to the last FTMS acknowledgement, and your rating. The acknowledgement measures when the trainer accepted the final request. Compare the sensor readings and your rating to judge how the load actually felt. Identical targets can indicate a load cap or overlapping gear corrections. A trainer may also reach its physical minimum resistance with multiple distinct targets.

Use **Stop & release** before editing the draft. Change one value, then repeat the same shift to compare. The load curve controls the progression, slope response, taper and bounds. Response controls the first shift step, subsequent resistance rise, command timing and simulated drag. The per-gear corrections add slope offsets, with plateaus if a correction would invert consecutive gears. Test results match the draft that produced them.

## Guide a calibration over MCP

Enable **local MCP access** in Fine-tune shifting. The tools share the app's local `openballern --mcp` stdio server. Follow the [Codex setup in the README](README.md#optional-ai-trainer) or configure the same executable and `--mcp` argument as a local stdio server in your Claude client. Reload the tool list after updating the app.

Try asking “Read my shifting calibration. Guide me through one easier and one harder shift near 90 rpm. Ask me how each felt and propose one change for the next test.”

| Tool | Purpose |
| --- | --- |
| `shifting_read` | Read the current draft, readiness, gear, FTP, cadence, power and recent trials. |
| `shifting_propose` | Stage a numeric parameter patch once the rider stops the test. |
| `shifting_rate` | Record the rider's stated rating for one measured shift. |

Proposals and ratings use the current `session_id` and `revision`. Read again after a stale request. Starting and stopping a test, shifting, saving and uploading are all rider actions in the app. Disabling access or closing the sheet removes the local endpoint. The app keeps the trial readings in memory while the sheet is open.

## Share a calibration

Open **Share**, confirm the trainer and cog or cassette model, and enter the tooth counts of the physical chainring and rear sprocket used in the test. Review the upload after rating at least one shift with the current draft. The review covers the device models and tooth counts, app and calibration format versions, parameters, and up to 12 rated trial summaries. Uploads include a random submission identifier for retries. The payload omits FTP, rider and account details, heart rate, BLE identifiers, and ride history.

The central server accepts confirmed submissions at `POST /v1/shifting-calibrations` and writes them to SQLite. The index groups results by trainer, cog and tooth counts. When comparing candidate defaults, compare similar cadence and slope, look for agreement across submissions, and check both shift directions before validating on hardware. Defaults can then ship in a future app update.

## References

- QZ distinguishes trainer-native ratio control from generic slope emulation and provides a per-gear offset table for FTMS-style control. Its Tacx discussion shows why recording physical gearing and distinguishing the trainer's resistance floor from a saturated software target matters. [QZ Tacx discussion](https://github.com/cagnulein/qdomyos-zwift/issues/5411) · [QZ virtual gearing wiki](https://github.com/cagnulein/qdomyos-zwift/wiki/Virtual-Gearing-on-QZ-with-Zwift,-Rouvy,-Mywhoosh-and-Traning-Peaks)
- SHIFTR documents a physics-based alternative for older trainers. Its published notes normalize each virtual chainring-to-sprocket ratio by the physical drivetrain ratio, then translate the adjusted load into a trainer command. The physical tooth counts make future comparisons possible across different setups. [SHIFTR calculation notes](https://github.com/JuergenLeber/SHIFTR/blob/main/VirtualShifting.md)
- Virtual Gears reports physical tests on the KICKR V5 using a Bluetooth proxy. That is a useful reference for an eventual trainer-specific control path. [Virtual Gears](https://github.com/sbroenne/VirtualGears)
- Wahoo lists trainer and firmware combinations for native virtual shifting. Openballern's fine-tuning mode uses standard FTMS simulation commands. [Wahoo's compatibility list](https://support.wahoofitness.com/hc/en-us/articles/16865097915666-Virtual-shifting-with-Wahoo-smart-trainers)

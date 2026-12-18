# Starmap Cruise

Starmap Cruise adds a Cruise action to Starfield's system map.

## Usage

While aboard your ship in space, open the system map from the pilot seat, a navigation console, or your personal starmap and highlight a supported destination. On keyboard and mouse, the added action uses your Cruise binding (`T` by default); on a gamepad, it uses your Cruise Mode Lock Course binding (`RB` / `R1` by default) so `LB` / `L1` stays free for vanilla Starmap Scan and Resources/Hide:

- **Tap** to close the map and mark the highlighted destination as your Cruise target. If Cruise is already active, the new course is requested immediately.
- **Hold** while Cruise is inactive to close the map, engage Cruise, and turn on Autopilot for the highlighted destination.
- For a planet or moon in another system, use **JUMP THEN CRUISE** from the pilot seat, a navigation console, or the personal shipboard starmap. The mod follows Starfield's vanilla route and travel flow, then engages Cruise and Autopilot after the same player ship reaches the destination system and flight has settled. If the jump places the ship directly at the selected body, the trip completes without engaging Cruise.

When roaming your ship, same-system planets, moons, and stations retain the same tap and hold behavior. Free-roam activation is rejected while the ship is landed, docked, loading, grav jumping, or still settling after travel.

The hold option is shown only when Cruise can be engaged. During a cooldown, while Cruise state is unavailable, or while Cruise is already active, the safe tap action may be the only option. A remote route started while roaming uses vanilla's menu travel/loading flow; it does not add a walkable grav-jump duration.

## Language support

The map action labels automatically follow Starfield's text language: English, French, German, Spanish (Spain), Italian, Polish, Portuguese (Brazil), Japanese, or Simplified Chinese. An unavailable or unsupported language falls back to English. Restart Starfield after changing its text language.

Translations are built into the DLL; no language files or additional settings are needed. Translation corrections require rebuilding the plugin. Diagnostic logs remain in English.

## Compatibility

- Astrogate: When `Astrogate.esm` is loaded, observe Astrogate's `RI_AutopilotState` and correlate one complete activity cycle with the pending remote route. Cruise handoff requires settled flight and the selected destination system/body.

Astrogate exposes the same inactive state for arrival and early disengage. So an ended trip inside the selected destination system is marked as arrival and an ended trip outside it as cancellation. An intentional disengage after Astrogate has already crossed into the destination system is treated as arrival and proceeds to normal Cruise handoff.

## Supported targets and limitations

Supported:

- Planets, moons and stations in the current system
- Planets and moons in another system

Currently unsupported:

- Stations in another system
- Generic non-station markers

Unsupported, ambiguous, or unresolved selections do not show an actionable Starmap Cruise prompt. 

## Build and test

Configure and build the plugin:

```powershell
xmake f -m releasedbg -y
xmake build
```
Generate `compile_commands.json`:

```powershell
xmake project -k compile_commands
```

### Checking cockpit audio

The private OSF Test Harness scenario in `tools/Test-CruiseAudio.ps1` uses a disposable MO2 profile on an interactive cloud runner. Stage the deployed `Starmap Cruise.dll`, the harness's audio-capable `OSFTestInput.exe`, and a copy of the Tau Ceti II cockpit save as `pilot.sfs` in `build/audio-verification/live`. The fixture starts at 24 m/s with Cruise inactive. The scenario uses the default keyboard bindings and the 16:9 system map. Keep saves and recordings private.

With permission to send input on the isolated runner, submit from the repository root in PowerShell 7.

```powershell
$hash = (Get-FileHash 'build/audio-verification/live/Starmap Cruise.dll').Hash
$testArgs = @('-ExpectedHash', $hash, '-Interactive')
& '..\..\OSF Test Harness\Submit-CloudTest.ps1' -Mod 'Starmap Cruise' -Case CruiseAudio `
    -ScriptPath 'tools/Test-CruiseAudio.ps1' -RepoRoot $PWD.Path -SkipBuild `
    -Include @('tools/Measure-CruiseAudio.ps1', 'build/audio-verification/live/*') `
    -ExtraArgs $testArgs -TimeoutSeconds 360
```

The test checks the loaded DLL hash, taps T on Tau Ceti I three times, and checks each map exit. Add `'-Engage'` to `$testArgs` to hold T instead. This variant confirms each Autopilot lock, exits Cruise, and clears the previous mark with a tap before the next hold.

Both variants record six seconds of Starfield process audio before the first action and after each return to normal flight. Music is disabled in the temporary profile. Each median RMS level over twenty 250 ms windows must stay within 1.5 dB of baseline. See `volume.json` in the fetched evidence and check that `result.json` reports cleanup. Recalculate with `./tools/Measure-CruiseAudio.ps1 -RunDirectory <evidence-directory>`.

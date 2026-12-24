# TouchBarFloor

Stops the Touch Bar on M1 and Intel (T2) MacBook Pros from flickering in dark rooms by keeping its brightness from dropping too low.

## The problem

On some Touch Bar MacBook Pros, the Touch Bar flickers when the room is dark. The Touch Bar sets its own brightness from the ambient light sensor, and it ignores the "Automatically adjust brightness" setting for the main display. In the dark it dims to its lowest level, and on affected units that is exactly where the flickering happens.

A quick way to check if this is your problem: when the Touch Bar flickers, shine your phone's flashlight at the top of the screen near the camera. If the flickering stops, this tool should help.

## What it does

TouchBarFloor runs quietly in the background and checks the Touch Bar brightness twice a second (ten times a second on Intel). If macOS dims it below the level you choose (the "floor"), it raises it back up. The default floor is maximum brightness on Apple silicon and 0.2 on Intel.

Brightness changes are temporary by design: no settings are saved, and if you stop or uninstall the tool, macOS takes back control on its own.

## Requirements

- A MacBook Pro with a Touch Bar: Apple silicon, or Intel with a T2 chip (2018 to 2020)
- Xcode Command Line Tools (install with `xcode-select --install`)
- No sudo or admin password needed

## Install

1. Download this repository and open Terminal in its folder.
2. Optional but recommended, test first:
   ```
   bash install.sh --build-only
   ~/Library/Application\ Support/TouchBarFloor/tbfloor set 1.0
   ```
   If the Touch Bar brightens, it works on your Mac.
3. Install it so it runs at every login:
   ```
   bash install.sh
   ```
   To use a different floor, pass a value from 0.0 to 1.0:
   ```
   bash install.sh 0.5
   ```

## Uninstall

```
bash uninstall.sh
```

## Other commands

```
~/Library/Application\ Support/TouchBarFloor/tbfloor status
```
Shows the current Touch Bar brightness, display state and driver brightness in nits.

The log is at `~/Library/Logs/TouchBarFloor.log`. If it shows the brightness being raised very often, macOS is fighting the tool, and a lower floor may feel smoother.

## Intel (T2) Macs

The calls used on Apple silicon return nothing on T2 Macs, so `install.sh` builds `tbfloor_intel.m` there instead. It has the same commands, but talks to the "Touch Bar Backlight" USB HID device through the public IOHIDManager API. Still no sudo needed.

- The scale is different: the value is a fraction of the raw range (up to 14660), so 0.2 on Intel is not the same brightness as 0.2 on Apple silicon. In a dim room macOS was seen using about 0.015 to 0.02.
- Start with the default of 0.2. On the test machine the flickering still happened with 0.1 (checking twice a second).
- macOS rewrites the brightness when the room light changes, up to 41 times in a minute on the test machine. The tool raises it again each time, so short dips remain: about 0.09 s each when checking every 0.1 s, compared with about 0.32 s when checking every 0.5 s.
- To test first, use `set 0.3` rather than `set 1.0`. The value stays until macOS changes it again.
- Burn-in: 0.5 is already a high value on this scale, so prefer the lowest floor that works.
- It only covers flickering while the Touch Bar is on. When macOS dims it or turns it off on idle, the tool leaves it alone, so flickering that starts on idle is not covered.
- When the tool stops, it puts back the last value macOS had chosen.
- The HID usages are not documented by Apple.
- Tested on one machine: a 13-inch 2020 MacBook Pro (MacBookPro16,2) on macOS 26.7.3. The value can be read, set and held there. Not confirmed yet: whether it stops the flickering, and reconnecting after sleep.
- Touch Bar models without a T2 chip (2016 and 2017) are not supported.

## Caveats

- **Apple silicon version tested on one machine only:** a 13-inch M1 MacBook Pro (MacBookPro17,1) on macOS 27.0.1. Other models and macOS versions may behave differently.
- **Uses private Apple APIs** (DFRBrightness and CoreBrightness) on Apple silicon, and undocumented HID usages on Intel. Any macOS update could break it. If it stops working after an update, try running `bash install.sh` again to rebuild.
- **Burn-in:** the Touch Bar is an OLED display. Running it at full brightness all the time may speed up burn-in of icons that stay in one place. If you are worried, use a lower floor such as 0.5.
- **This is a workaround, not a repair.** If your Touch Bar also flickers in bright light, it is likely a hardware fault.
- This project was written with help from an AI assistant (Claude). Use it at your own risk.

## Credits

The method for reading and setting the Touch Bar brightness comes from [TouchBarController](https://github.com/skimmilk/TouchBarController) (MIT License). Parts of `tbfloor.m` are adapted from its source. See `LICENSE`.

The panel levels used in `tbfloor_intel.m` are the ones described in Linux's [hid-appletb-bl](https://github.com/torvalds/linux/blob/master/drivers/hid/hid-appletb-bl.c) driver (no code was copied).

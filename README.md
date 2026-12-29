# Windows Tools

Small Windows utilities I wrote for my own PC. They use only what ships with Windows, so there is nothing to install.

## Screen Brightness

A small window with a brightness slider for each monitor. It changes the monitor's own backlight over DDC/CI, the way the buttons on the monitor do. Double-click `screen-brightness/Screen Brightness.cmd`. Monitors with DDC/CI turned off can't be controlled.

## PC Optimizer

Reversible gaming tweaks: the high performance power plan, Game Mode on, background game recording off, and old temp files cleared.

```powershell
.\pc-optimizer.ps1          # report only, changes nothing
.\pc-optimizer.ps1 -Apply   # save the old settings, then apply
.\pc-optimizer.ps1 -Undo    # put the old settings back (deleted temp files stay deleted)
```

## Minecraft side-button minimize

The front side button on the mouse minimizes Minecraft, and the back one brings it back. Add `-Stop` to turn it off.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File minecraft-side-button-minimize.ps1
```

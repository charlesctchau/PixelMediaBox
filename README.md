# Pixel Media Box (v7 - 9 tools, reviewed)

## Run
1. Open Terminal in this folder and run `python3 gen_proj.py . com.charleschau.pixelmediabox`, then `open PixelMediaBox.xcodeproj`, pick an iPhone simulator and press Cmd+R.
   (or `./build.sh` to build + launch from the command line)
2. Real iPhone: set your Team in Signing & Capabilities, pick the phone, Cmd+R.
3. Simulator tip: drag video/photo files onto the Simulator window to add them to Photos.

If you add a new .swift file under Sources/, re-run gen_proj.py.

## Signing team
Put your Apple Developer Team ID in a local `.team_id` file (git-ignored) to override the default team JAG36BFG9V:
`echo YOURTEAMID > .team_id`

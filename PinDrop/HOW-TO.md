# How to build and test PinDrop Terminus — plain steps

Read only this file. Six steps.

## Step 1. Save your work

Open a terminal and run these lines, one block at a time:

```
cd /c/Users/yash/PinDrop/PinDrop
git add -A
git commit -m "Terminus backend scaffold"
git push -u origin feat/terminus-backend
```

The last line uploads the branch. GitHub Actions starts the build.

## Step 2. Get the app file

1. Go to github.com/Landon0401/PinDrop
2. Click **Actions**.
3. Click the newest **PinDrop Terminus CI** run.
4. When it is green, scroll down and download **PinDrop-terminus-unsigned**.
5. Unzip it. You get `PinDrop-terminus-unsigned.ipa`.

If the run is red, send the error lines to Buffy.

## Step 3. Install it

Install the `.ipa` with SideStore, the same way you install PinDrop now.
Standard Mode works like before. Nothing else changed.

## Step 4. Read your offsets

1. Open PinDrop.
2. Go to **Settings**.
3. Find the **Engine** section.
4. Tap **Terminus dry run**.
5. Wait. It can take one minute or more. Keep the app open.
6. Read the result line. It looks like this:

```
Dry run: OK
kernel_base=0xfffffff007004000 slide=0x... macho_magic=0xfeedfacf
allproc=0xfffffff0091a2b30 pid_off=0x2b8 ucred_off=0x20 | placeholders present: copy these values into offsets.json
```

If it says "Dry run: ... failed", send that line to Buffy. Do not repeat the dry run many times.

## Step 5. Put the offsets in the file

Open these two files. They must hold the same text:

- `offsets.json` (in the repo root)
- `PinDrop/Resources/offsets.json`

In both files, change the `offsets` block to the three numbers the dry run printed:

```json
"offsets": {
  "allproc_off": "0xfffffff0091a2b30",
  "pid_off": "0x2b8",
  "ucred_off": "0x20",
  "ofiles_off": "0x0"
}
```

Keep `ofiles_off` at `0x0`. Leave `verified_builds` empty.

Then save, commit and push again:

```
cd /c/Users/yash/PinDrop/PinDrop
git add offsets.json PinDrop/Resources/offsets.json
git commit -m "Add iPhone 17 Terminus offsets"
git push
```

The app reads the remote copy at the repo root only after you merge the branch
into `main`. Before that, the app uses the copy inside the app.

## Step 6. Know what works

After step 5:

- **Dry run:** works. It proves the offsets fit your phone.
- **Tunnel-Free toggle:** still off. The code that sends a fake location to
  iOS (hooks 3 and 4) is not written yet. This is the next job. It needs a
  separate port from Cyanide-terminus.
- **Standard Mode:** works as before.

So you can build, install, and run the dry run now. Real Tunnel-Free
spoofing waits for the next piece of work.

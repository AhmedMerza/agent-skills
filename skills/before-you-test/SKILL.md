---
name: before-you-test
description: "Last check before a person is asked to run a real test: on a device, with an outside company's system or library, or with anything that can be used only once (activation code, live payment, production key, message to a real customer). Compares the build with the vendor's own guide and delivered files, scans the finished build for missing parts, and states which steps have never run and what can't be undone. Use on your own, without being asked, before 'please tap / install / register / pay / scan / plug it in and try', and after such a test fails, before asking for the next try. Not for a look at a page or a screenshot, not for whole-app readiness (`ready-check`), not for a diff (`ship-check`)."
---

# /before-you-test: is this worth a person's time and a one-time code?

A person's test is the most expensive check there is, and some can't be repeated. Everything a machine or a document could have told you must be known before you ask.

**Restraint.** Nothing external, nothing one-time, and you ran the same step yourself on the same build? Say so in one line and ask. Otherwise do all five steps. They read files, so they usually take minutes.

## 1. Vendor's list against the build

Open the vendor's guide and the folder they delivered. Don't work from memory or from an earlier summary. Write one row per item:

| item | where the vendor says so (page/line) | in this build? (file:line) | if not, why that is safe |
|---|---|---|---|

- **Every file delivered**, every dependency the guide lists, every key, permission, setting, allowed device and server-side step. An unopened delivered file is a row, not a footnote.
- **Every error the guide documents** for the steps the person will do. Each is a mistake others already made: check we haven't made it.
- "Not needed" requires evidence from the guide or the code. "It built" is not evidence: parts loaded while running fail only when reached.

## 2. Scan the finished build

Scan the exact file the person will install, not the source.

- **Android:** `python3 -I <this skill>/scripts/missing_classes.py app.apk <every vendor .aar/.jar>`, including the files you think you don't need. For each class still listed, add the part or write why it can't be reached. Also check that the methods the library calls exist in the version you added.
- **Others:** use the platform's own tool on the built output: `otool -L` and embedded frameworks (iOS/macOS), `dumpbin /dependents` (Windows), `ldd` (Linux), `jdeps --missing-deps` (JVM), a clean install plus an import of the vendor package (Node, Python, PHP).

**One missing part means look for all of them.** Never add the one that crashed and ask for another try.

## 3. Walk past the last step that ever worked

List the steps in order, through the vendor's success screen and one step beyond. Mark each: `ran on this build` · `ran on an older build` · `never ran`. For every `never ran` step, read the code it enters and say what would stop it. Run whatever a sandbox, emulator, stub or vendor test mode allows. A failure early in the flow hides everything after it.

## 4. What can't be undone

Name each thing the test uses up or changes: one-time code, money, a registration, stored data, a message sent. For each: at which exact tap, what is left if the app dies right after it, and how to recover. If a crash after that point would lose it, fix or prove the steps after it first, or ask the vendor for a spare.

Make sure a failure will explain itself: the reason must be shown and saved, and you must know how you'll read it.

## 5. Ask

```
Verdict: READY / NOT READY
Build: <version> · scan: <0 missing, or each one with its reason>
Never run before: <steps, or "none">
Can't be undone: <what, at which tap, or "nothing">
Do: <the few taps, in order> · Stop when: <screen>
If it fails: <what to leave alone, how I read the reason>
```

NOT READY goes back to work, not to the person. If the person chooses to test anyway, they choose knowing the two middle lines.

## After a failed test

Rerun steps 1–3 in full before the next request, even when the cause looks obvious. Then write which step should have caught it; if none would have, fix this skill.

## Limits

The scan sees names in the code. It can't see a class name built while running, a wrong setting, or the vendor's server. Say these remain.

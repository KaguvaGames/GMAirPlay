#!/bin/bash
# From the laptop: copies the repository to the Windows PC (C:\gmx\gmairplay\GMAirPlay), builds the demo, runs the
# autotest in the logged-in desktop session, and brings the results (<out folder>) back.
#     bash tools/windows/all.sh <out folder>
set -e
OUT="${1:?out folder}"; mkdir -p "$OUT"
cd "$(dirname "$0")/../../.."
q() { grep -v "post-quantum\|store now\|server may need" || true; }
ssh windowspc 'cmd /c "if not exist C:\gmx\gmairplay mkdir C:\gmx\gmairplay"' 2>&1 | q
ssh windowspc 'cmd /c "rmdir /s /q C:\gmx\gmairplay\GMAirPlay\source\GMAirPlay_gml\objects C:\gmx\gmairplay\GMAirPlay\source\GMAirPlay_gml\rooms"' > /dev/null 2>&1 || true
tar cf - --exclude=.git --exclude=out --exclude='*.dylib' --exclude='*.so' GMAirPlay | ssh windowspc 'cd C:\gmx\gmairplay && tar xf -' 2>&1 | q
PS='powershell -NoProfile -ExecutionPolicy Bypass -File C:\gmx\gmairplay\GMAirPlay\tools\windows'
ssh windowspc "$PS\\task.ps1" 2>&1 | q
scp -q "windowspc:C:/gmx/gmairplay/work/out/*" "$OUT/" 2>&1 | q

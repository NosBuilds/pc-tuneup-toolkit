#!/usr/bin/env bash
# Builds the ready-to-run release zip: the launcher .exe plus the contents of toolkit/.
# Build-time only; the app itself never downloads anything. See src/launcher/BUILD.md.
#
#   DOTNET=/path/to/dotnet CSC_DLL=/path/to/Roslyn/bincore/csc.dll \
#   NETFX_REFS=/path/to/build/.NETFramework/v4.8 \
#   tools/make-release.sh [output-folder]
#
# NETFX_REFS is the v4.8 folder of Microsoft's reference-assembly package
# Microsoft.NETFramework.ReferenceAssemblies.net48 (on nuget.org). On Windows you can instead build the .exe
# with the built-in csc.exe (BUILD.md) and pass it in with LAUNCHER_EXE=/path/to/exe.
#
# What goes in the zip: only files git would commit (tracked files plus new files that .gitignore does not
# ignore). The script copies exactly that list into a scratch folder first and builds from the copy, so local
# Reports, Prefs, logs, a local never-touch.json, editor leftovers or an old .exe/.zip in the working tree
# can never end up in the release. It stops if a listed file matches an ignore rule (a tracked file that
# .gitignore would hide) or has a name that should never ship. It does not touch the repository's history,
# index or tags.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$repo/../pc-tuneup-toolkit-release}"
version="$(sed -n "s/.*Version *= *'\([0-9.]*\)'.*/\1/p" "$repo/toolkit/Toolkit/lib/Common.ps1" | head -1)"
[ -n "$version" ] || { echo "could not read the version from Common.ps1" >&2; exit 1; }
name="PC-Tune-up-Toolkit-${version}-public"
zip_date="${ZIP_DATE:-2026-12-08}"      # fixed timestamp for every entry, so the zip is reproducible
snap="$(mktemp -d)"
trap 'rm -rf "$snap"' EXIT

# 1. The would-be-committed file list (NUL separated), checked against the ignore rules.
list="$snap/files.lst"
git -C "$repo" ls-files -z --cached --others --exclude-standard -- toolkit src/launcher LICENSE > "$list"
if git -C "$repo" ls-files -z --cached --others --exclude-standard -- toolkit src/launcher LICENSE \
    | git -C "$repo" check-ignore --no-index -z --stdin -q; then
    echo "a file in the release list matches an ignore rule (tracked but ignored); fix .gitignore or untrack it" >&2
    exit 1
fi
# 2. Copy exactly those files into the scratch snapshot.
mkdir -p "$snap/tree"
while IFS= read -r -d '' f; do
    [ -f "$repo/$f" ] || continue          # listed in the index but deleted from the working tree
    mkdir -p "$snap/tree/$(dirname "$f")"
    cp "$repo/$f" "$snap/tree/$f"
done < "$list"
rm -f "$list"
bad="$(cd "$snap/tree" && find . -type f \( -iname '*.bak' -o -iname '*.old' -o -iname '*.orig' -o -iname '*.tmp' \
    -o -iname '*~' -o -iname '*.swp' -o -iname '*.log' -o -iname '*.exe' -o -iname '*.zip' -o -iname '*.pdb' \
    -o -iname 'never-touch.json' -o -path '*/Reports/*' -o -path '*/Prefs/*' \))"
[ -z "$bad" ] || { echo "files that must not ship were in the list:" >&2; echo "$bad" >&2; exit 1; }

# 3. Build the launcher from the snapshot's source.
mkdir -p "$out"
exe="$out/PC Tune-up Toolkit.exe"
if [ -n "${LAUNCHER_EXE:-}" ]; then
    cp "$LAUNCHER_EXE" "$exe"
else
    : "${DOTNET:?set DOTNET (or LAUNCHER_EXE)}" "${CSC_DLL:?set CSC_DLL}" "${NETFX_REFS:?set NETFX_REFS}"
    (cd "$snap/tree/src/launcher" && "$DOTNET" "$CSC_DLL" /nologo /target:winexe /platform:anycpu /optimize+ /debug- \
        /deterministic /nostdlib+ /noconfig \
        "/reference:$NETFX_REFS/mscorlib.dll" "/reference:$NETFX_REFS/System.dll" \
        "/reference:$NETFX_REFS/System.Windows.Forms.dll" \
        /win32icon:../../toolkit/Toolkit/app.ico /win32manifest:app.manifest "/out:$exe" Launcher.cs)
fi

# 4. Zip the snapshot.
python3 - "$snap/tree" "$exe" "$out/$name.zip" "$zip_date" "$version" <<'PY'
import sys, zipfile, os
tree, exe, dest, zdate, version = sys.argv[1:6]
y, m, d = (int(x) for x in zdate.split('-'))
ts = (y, m, d, 12, 0, 0)
files = []
for root, _, names in os.walk(os.path.join(tree, 'toolkit')):
    for n in names:
        files.append(os.path.relpath(os.path.join(root, n), tree).replace(os.sep, '/'))
files.sort()
v = (version + '.0').encode('utf-16-le')
data = open(exe, 'rb').read()
if v not in data: sys.exit('the .exe does not carry version ' + version + '.0')
def add(z, arc, raw):
    zi = zipfile.ZipInfo(arc, ts); zi.compress_type = zipfile.ZIP_DEFLATED; zi.external_attr = 0o644 << 16
    z.writestr(zi, raw)
if os.path.exists(dest): os.remove(dest)
with zipfile.ZipFile(dest, 'w') as z:
    add(z, 'PC Tune-up Toolkit.exe', data)
    entries = []
    for f in files:
        raw = open(os.path.join(tree, f), 'rb').read()
        if f.lower().endswith('.cmd'): raw = raw.replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')   # cmd.exe wants CRLF
        entries.append((f[len('toolkit/'):], raw))
    entries.append(('LICENSE.txt', open(os.path.join(tree, 'LICENSE'), 'rb').read()))
    for arc, raw in sorted(entries): add(z, arc, raw)
print(dest)
PY
(cd "$out" && sha256sum "$name.zip" > "$name.zip.sha256" && cat "$name.zip.sha256")

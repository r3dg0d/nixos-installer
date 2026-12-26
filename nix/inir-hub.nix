# iNiR's panels are not in iNiR itself: on its first start the shell installs
# them from a catalogue on inir.space. That catalogue only serves the newest
# versions, so a pinned iNiR stops getting any panels, and shows nothing, once
# they require a newer shell. This is the same catalogue, built from a revision
# that fits the pinned iNiR. It also makes the first login work offline.
{ lib, runCommand, bash, jq, src, inir }:

runCommand "inir-hub-for-${inir.version}"
{
  nativeBuildInputs = [ bash jq ];
} ''
  cp -r --no-preserve=mode ${src} hub
  cd hub

  # Fails with the names of the items this iNiR is too old for.
  bash tools/min-inir.sh ${lib.escapeShellArg (lib.head (lib.splitString "+" inir.version))}

  export HOME=$TMPDIR
  ${lib.getExe inir.prebuilt.inir-cli} hub build
  jq -e '[.items[] | select(.kind == "family") | .id] | contains(["ii", "iris", "waffle"])' dist/index.json >/dev/null
  mv dist $out
''

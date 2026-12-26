# A program that needs a newer OpenGL than a virtual GPU offers, told to draw
# on the CPU instead. Same package otherwise, so it can stand in for it.
{ lib, symlinkJoin, makeWrapper }: package:

symlinkJoin {
  inherit (package) pname version meta;
  paths = [ package ];
  nativeBuildInputs = [ makeWrapper ];
  passthru = removeAttrs (package.passthru or { }) [ "tests" ];
  postBuild = ''
    wrapProgram $out/bin/${package.meta.mainProgram} --set-default LIBGL_ALWAYS_SOFTWARE 1
    # Units and desktop entries name the original by its full path.
    grep -RlF ${package}/bin/ $out/share | while read -r file; do
      sed 's|${package}/bin/|'$out'/bin/|g' "$file" >"$file.new"
      rm "$file"
      mv "$file.new" "$file"
    done
  '';
}

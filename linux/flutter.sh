#!/usr/bin/env bash
set -euo pipefail

platform=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
shared="$platform/../mac"
project="$platform/build/flutter-project"

mkdir -p -- "$project/linux/flutter"
for name in pubspec.yaml pubspec.lock analysis_options.yaml l10n.yaml; do
  if ! cmp -s -- "$shared/$name" "$project/$name"; then
    cp -- "$shared/$name" "$project/$name"
  fi
done
ln -sfnT -- "$shared/../shared" "$project/../shared"
for name in assets lib; do
  ln -sfnT -- "$shared/$name" "$project/$name"
done
if [[ -d "$shared/test" ]]; then
  ln -sfnT -- "$shared/test" "$project/test"
  # The shared unattended service test reads the LaunchAgent plists and package scripts.
  mkdir -p -- "$project/macos"
  ln -sfnT -- "$shared/macos/packaging" "$project/macos/packaging"
elif [[ -L "$project/test" ]]; then
  rm -- "$project/test"
fi

# Keep Flutter-generated files in the build workspace and native sources in linux/.
for name in CMakeLists.txt engine runner; do
  ln -sfnT -- "$platform/$name" "$project/linux/$name"
done
ln -sfnT -- "$platform/flutter/CMakeLists.txt" "$project/linux/flutter/CMakeLists.txt"

cd -- "$project"
exec flutter "$@"

#!/bin/sh
# Build one recovery zip per target layout into out/.
set -e
cd "$(dirname "$0")"
rm -rf out stage; mkdir -p out
for t in stock treble-system treble-userdata 4gb 4gb-treble-system 4gb-treble-userdata reclaim super; do
	mkdir -p stage/META-INF/com/google/android
	cp update-binary stage/META-INF/com/google/android/update-binary
	echo '# this is a dummy file, the magic is in update-binary' > stage/META-INF/com/google/android/updater-script
	cp sgdisk stage/sgdisk
	echo "TARGET=$t" > stage/layout.conf
	(cd stage && zip -q -X -r ../out/tissot-gpt-to-$t.zip META-INF sgdisk layout.conf)
	rm -rf stage
done
(cd out && sha256sum *.zip > SHA256SUMS)
ls out

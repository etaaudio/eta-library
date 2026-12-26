# make: the library as a small app of its own. make test: search, order, tempo and scanning (needs ffmpeg for the tagged files).
ARCH  ?= $(shell uname -m)
SWIFT := swiftc -swift-version 5 -parse-as-library -target $(ARCH)-apple-macos14.0
PARTS := Library.swift FolderScan.swift FLACHeader.swift Tempo.swift from-eta/Cover.swift from-eta/CoverHue.swift from-eta/DSDTags.swift

APP   := build/ETA Library.app

app: build/eta-library
	mkdir -p "$(APP)/Contents/MacOS"
	cp demo/Info.plist "$(APP)/Contents/Info.plist"
	cp build/eta-library "$(APP)/Contents/MacOS/ETA Library"
	codesign -s - -f "$(APP)"

build/eta-library: $(PARTS) CoverFlow.swift demo/Demo.swift
	@mkdir -p build
	$(SWIFT) -O $^ -o $@

test: $(PARTS) tests/library_test.swift
	@mkdir -p build
	$(SWIFT) -O $^ -o build/library_test
	sh tests/make_music.sh build/music
	build/library_test build/music

clean:
	rm -rf build

.PHONY: app test clean

CC = xcrun clang
FLAGS = -Os -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=12.0
CORE = src/Curve.m src/CodexResets.m src/Providers.m src/Reset.m src/Usage.m src/Watch.m src/T3.m
GUI = src/App.m src/Dashboard.m
HEADERS = src/Providers.h src/CodexResets.h src/Curve.h src/Dashboard.h src/Style.h src/Usage.h
APP = Token usage shitting detector.app
APPDIR = $(HOME)/Applications
BINDIR = $(HOME)/.local/bin

.PHONY: all app install clean test preview
all: app build/tusd

build:
	mkdir -p build

build/tusd: $(CORE) src/Usage.h src/Providers.h src/CodexResets.h src/Curve.h src/CLI.m | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices $(CORE) src/CLI.m -o $@

build/Detector: $(CORE) $(GUI) $(HEADERS) | build
	$(CC) $(FLAGS) -framework AppKit -framework CoreServices $(CORE) $(GUI) -o $@

build/Icon.icns: tools/Icon.m assets/detector.png | build
	mkdir -p build/Icon.iconset
	$(CC) $(FLAGS) -framework AppKit tools/Icon.m -o build/draw-icon
	./build/draw-icon
	iconutil -c icns build/Icon.iconset -o $@

app: build/Detector build/Icon.icns assets/OpenAI-Blossom-White.svg
	mkdir -p "build/$(APP)/Contents/MacOS" "build/$(APP)/Contents/Resources"
	cp build/Detector "build/$(APP)/Contents/MacOS/"
	cp build/Icon.icns "build/$(APP)/Contents/Resources/"
	cp build/Icon.iconset/icon_128x128.png "build/$(APP)/Contents/Resources/DetectorLogo.png"
	cp assets/OpenAI-Blossom-White.svg "build/$(APP)/Contents/Resources/"
	cp src/Info.plist "build/$(APP)/Contents/"
	codesign --force --sign - "build/$(APP)"

install: all
	mkdir -p "$(APPDIR)" "$(BINDIR)"
	ditto "build/$(APP)" "$(APPDIR)/$(APP)"
	install -m755 build/tusd "$(BINDIR)/tusd"

preview: build/Icon.icns assets/OpenAI-Blossom-White.svg tools/Preview.m $(CORE) $(GUI) $(HEADERS) | build
	mkdir -p docs
	$(CC) $(FLAGS) -framework AppKit -framework CoreServices $(CORE) src/Dashboard.m tools/Preview.m -o build/preview
	./build/preview

build/check-hours: tests/ActivePage.m $(CORE) src/Usage.h src/Providers.h src/CodexResets.h src/Curve.h | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices $(CORE) tests/ActivePage.m -o $@

test: build/tusd build/check-hours
	./build/check-hours
	python3 tests/test.py

clean:
	rm -rf build

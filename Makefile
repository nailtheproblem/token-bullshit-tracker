CC = xcrun clang
FLAGS = -Os -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=12.0
CORE = src/BullshitIndex.m src/History.m src/Trends.m src/Curve.m src/CodexResets.m src/Providers.m src/Reset.m src/Usage.m src/Watch.m src/T3.m
GUI = src/App.m src/Dashboard.m src/TrendView.m src/ScoreView.m
HEADERS = src/ScoreView.h src/BullshitIndex.h src/Drawing.h src/TrendView.h src/History.h src/Trends.h src/LogReader.h src/Providers.h src/CodexResets.h src/Curve.h src/Dashboard.h src/Style.h src/Usage.h
APP = Token BS Detector.app
APPDIR = $(HOME)/Applications
BINDIR = $(HOME)/.local/bin

.PHONY: all app install clean test preview package
all: app build/tbd

build:
	mkdir -p build

build/universal/Detector build/universal/tbd: ARCH_FLAGS = -arch arm64 -arch x86_64

build/tbd build/universal/tbd: $(CORE) $(HEADERS) src/CLI.m Makefile | build
	mkdir -p $(@D)
	$(CC) $(FLAGS) $(ARCH_FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) src/CLI.m -o $@

build/Detector build/universal/Detector: $(CORE) $(GUI) $(HEADERS) Makefile | build
	mkdir -p $(@D)
	$(CC) $(FLAGS) $(ARCH_FLAGS) -framework AppKit -framework CoreServices -lsqlite3 $(CORE) $(GUI) -o $@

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
	install -m755 build/tbd "$(BINDIR)/tbd"

package: build/universal/Detector build/universal/tbd build/Icon.icns
	bash tools/package.sh "$(APP)"

preview: build/Icon.icns assets/OpenAI-Blossom-White.svg tools/Preview.m $(CORE) $(GUI) $(HEADERS) | build
	mkdir -p docs
	$(CC) $(FLAGS) -framework AppKit -framework CoreServices -lsqlite3 $(CORE) src/Dashboard.m src/TrendView.m src/ScoreView.m tools/Preview.m -o build/preview
	./build/preview

build/check-hours: tests/ActivePage.m $(CORE) $(HEADERS) | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/ActivePage.m -o $@

build/check-trends: tests/Trends.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/Trends.m -o $@

build/check-index: tests/Index.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/Index.m -o $@

test: build/tbd build/check-hours build/check-trends build/check-index
	./build/check-hours
	./build/check-trends
	./build/check-index
	python3 tests/test.py

clean:
	rm -rf build

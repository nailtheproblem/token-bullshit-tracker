CC = xcrun clang
JSON_FLAGS = -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_NON_STANDARD=1 -DYYJSON_DISABLE_FILE=1
FLAGS = $(JSON_FLAGS) -O3 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=12.0
CORE = src/LiveLogs.m src/LogParser.m src/CodexSpeed.m src/BullshitIndex.m src/History.m src/Trends.m src/Curve.m src/CodexResets.m src/Providers.m src/Reset.m src/Usage.m src/Watch.m src/T3.m
CLI = src/CLI.m src/Terminal.m src/TerminalView.m
GUI = src/App.m src/Dashboard.m src/TrendView.m src/ScoreView.m
HEADERS = src/LiveLogs.h src/ScoreView.h src/BullshitIndex.h src/Drawing.h src/TrendView.h src/History.h src/Trends.h src/LogReader.h src/Providers.h src/CodexSpeed.h src/CodexResets.h src/Curve.h src/Dashboard.h src/Style.h src/Usage.h
APP = Token BS Tracker.app
APPDIR = $(HOME)/Applications
BINDIR = $(HOME)/.local/bin

.PHONY: all app install clean test preview package
all: app build/tbt

build:
	mkdir -p build

build/universal/Tracker build/universal/tbt build/universal/yyjson.o: ARCH_FLAGS = -arch arm64 -arch x86_64

build/yyjson.o build/universal/yyjson.o: vendor/yyjson/yyjson.c vendor/yyjson/yyjson.h Makefile | build
	mkdir -p $(@D)
	$(CC) $(JSON_FLAGS) -O3 -mmacosx-version-min=12.0 $(ARCH_FLAGS) -c $< -o $@

build/universal/Tracker build/universal/tbt: build/universal/yyjson.o
build/tbt build/Tracker preview build/check-hours build/check-trends build/check-index build/check-live build/live-probe: build/yyjson.o

build/tbt build/universal/tbt: $(CORE) $(HEADERS) $(CLI) src/Terminal.h Makefile | build
	mkdir -p $(@D)
	$(CC) $(FLAGS) $(ARCH_FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) $(CLI) $(@D)/yyjson.o -o $@

build/Tracker build/universal/Tracker: $(CORE) $(GUI) $(HEADERS) Makefile | build
	mkdir -p $(@D)
	$(CC) $(FLAGS) $(ARCH_FLAGS) -framework AppKit -framework CoreServices -lsqlite3 $(CORE) $(GUI) $(@D)/yyjson.o -o $@

build/Icon.icns: tools/Icon.m assets/tracker.png | build
	mkdir -p build/Icon.iconset
	$(CC) $(FLAGS) -framework AppKit tools/Icon.m -o build/draw-icon
	./build/draw-icon
	iconutil -c icns build/Icon.iconset -o $@

app: build/Tracker build/tbt build/Icon.icns assets/OpenAI-Blossom-White.svg
	mkdir -p "build/$(APP)/Contents/MacOS" "build/$(APP)/Contents/Resources"
	cp build/Tracker build/tbt "build/$(APP)/Contents/MacOS/"
	cp build/Icon.icns "build/$(APP)/Contents/Resources/"
	cp build/Icon.iconset/icon_128x128.png "build/$(APP)/Contents/Resources/TrackerLogo.png"
	cp assets/OpenAI-Blossom-White.svg "build/$(APP)/Contents/Resources/"
	cp vendor/yyjson/LICENSE "build/$(APP)/Contents/Resources/yyjson-LICENSE"
	cp src/Info.plist "build/$(APP)/Contents/"
	codesign --force --sign - "build/$(APP)"

install: all
	mkdir -p "$(APPDIR)" "$(BINDIR)"
	ditto "build/$(APP)" "$(APPDIR)/$(APP)"
	install -m755 build/tbt "$(BINDIR)/tbt"

package: build/universal/Tracker build/universal/tbt build/Icon.icns
	bash tools/package.sh "$(APP)"

preview: build/Icon.icns assets/OpenAI-Blossom-White.svg tools/Preview.m $(CORE) $(GUI) $(HEADERS) | build
	mkdir -p docs
	$(CC) $(FLAGS) -framework AppKit -framework CoreServices -lsqlite3 $(CORE) src/Dashboard.m src/TrendView.m src/ScoreView.m tools/Preview.m build/yyjson.o -o build/preview
	./build/preview

build/check-hours: tests/ActivePage.m $(CORE) $(HEADERS) | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/ActivePage.m build/yyjson.o -o $@

build/check-trends: tests/Trends.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/Trends.m build/yyjson.o -o $@

build/check-index: tests/Index.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/Index.m build/yyjson.o -o $@

build/check-live: tests/Live.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/Live.m build/yyjson.o -o $@

build/live-probe: tests/LiveProbe.m $(CORE) $(HEADERS) Makefile | build
	$(CC) $(FLAGS) -framework Foundation -framework CoreServices -lsqlite3 $(CORE) tests/LiveProbe.m build/yyjson.o -o $@

test: build/tbt build/check-hours build/check-trends build/check-index build/check-live build/live-probe
	./build/check-hours
	./build/check-trends
	./build/check-index
	bash tests/live.sh
	python3 tests/test.py
	python3 -B tests/test_speed.py
	python3 -B tests/test_resets.py
	python3 -B tests/test_terminal.py

clean:
	rm -rf build

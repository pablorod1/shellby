# Shellby — terminal propio sobre libghostty
#
#   make            compila Ghostty (si hace falta) y empaqueta build/Shellby.app
#   make install    copia la app a ~/Applications y shellbyctl a ~/.local/bin
#   make claude     instala hooks y statusLine de Claude Code (con copia de seguridad)
#   make test       tests del núcleo

GHOSTTY_REF   ?= 7c727a2
GHOSTTY_DIR   := vendor/ghostty
XCFRAMEWORK   := $(GHOSTTY_DIR)/macos/GhosttyKit.xcframework
APP           := build/Shellby.app
BIN           := .build/release
INSTALL_APP   := $(HOME)/Applications/Shellby.app
INSTALL_CTL   := $(HOME)/.local/bin/shellbyctl

.PHONY: all app ghostty install claude test run clean icon

all: app

$(GHOSTTY_DIR):
	git clone https://github.com/ghostty-org/ghostty $(GHOSTTY_DIR)
	git -C $(GHOSTTY_DIR) checkout $(GHOSTTY_REF)

# Requiere Zig (brew install zig) y el Metal Toolchain (xcodebuild -downloadComponent MetalToolchain).
$(XCFRAMEWORK): | $(GHOSTTY_DIR)
	cd $(GHOSTTY_DIR) && zig build -Demit-xcframework=true -Demit-macos-app=false \
		-Dxcframework-target=native -Doptimize=ReleaseFast

ghostty: $(XCFRAMEWORK)

app: $(XCFRAMEWORK)
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(BIN)/Shellby $(BIN)/shellbyctl $(APP)/Contents/MacOS/
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	# Recursos de Ghostty: integración de shell (OSC 7 → cwd por pestaña) y terminfo xterm-ghostty.
	cp -R $(GHOSTTY_DIR)/zig-out/share/ghostty $(APP)/Contents/Resources/ghostty
	cp -R $(GHOSTTY_DIR)/zig-out/share/terminfo $(APP)/Contents/Resources/terminfo
	[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $(APP)/Contents/Resources/ || true
	codesign --force --deep --sign - $(APP)
	@echo "✓ $(APP)"

install: app
	mkdir -p $(HOME)/Applications $(HOME)/.local/bin
	rm -rf $(INSTALL_APP)
	cp -R $(APP) $(INSTALL_APP)
	cp $(BIN)/shellbyctl $(INSTALL_CTL)
	codesign --force --sign - $(INSTALL_CTL)
	@echo "✓ $(INSTALL_APP)"
	@echo "✓ $(INSTALL_CTL)"

# Regenera Resources/AppIcon.icns desde scripts/make-icon.swift
icon:
	mkdir -p build/AppIcon.iconset
	swift scripts/make-icon.swift build/icon-1024.png
	for s in 16 32 128 256 512; do \
		sips -z $$s $$s build/icon-1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null; \
		sips -z $$((s*2)) $$((s*2)) build/icon-1024.png --out build/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

claude:
	python3 scripts/install-claude-integration.py $(INSTALL_CTL)

test:
	swift test

run: app
	open $(APP)

clean:
	rm -rf build .build

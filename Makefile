.PHONY: app run debug test clean

INSTALL_PATH = /Applications/Listen.app
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

app:
	./scripts/build-app.sh release

# Rebuild, install to /Applications (Open at Login and the Accessibility permission
# expect a stable location), quit any running copy, and launch.
run: app
	-pkill -x Listen
	@while pgrep -x Listen >/dev/null; do sleep 0.2; done
	rm -rf "$(INSTALL_PATH)"
	cp -R build/Listen.app "$(INSTALL_PATH)"
	$(LSREGISTER) -f "$(INSTALL_PATH)"
	open "$(INSTALL_PATH)" || (sleep 1 && open "$(INSTALL_PATH)")

debug:
	./scripts/build-app.sh debug
	-pkill -x Listen
	open build/Listen.app

test:
	swift test

clean:
	rm -rf .build build

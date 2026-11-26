.PHONY: build run app install dmg clean
build:
	swift build
run: app
	open build/MacPorts.app
app:
	./scripts/bundle.sh
install:
	./scripts/bundle.sh --install && open /Applications/MacPorts.app
dmg:
	./scripts/make-dmg.sh $(VERSION)
clean:
	rm -rf .build build

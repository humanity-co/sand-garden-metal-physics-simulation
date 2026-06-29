SWIFT_FILES = main.swift WindowController.swift InputManager.swift MetalView.swift SwitcherView.swift
OUT = sandgarden

all: build

build:
	swiftc $(SWIFT_FILES) -o $(OUT) \
		-framework AppKit \
		-framework Metal \
		-framework MetalKit \
		-framework AVFoundation \
		-Onone

run: build
	./$(OUT)

clean:
	rm -f $(OUT)

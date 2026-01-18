IMAGE_NAME := uconsole-builder

build-docker:
	docker build -t $(IMAGE_NAME) .

build: build-docker
	docker run --rm --privileged \
		--platform linux/amd64 \
		-v $(PWD):/build \
		$(IMAGE_NAME) \
		./scripts/build.sh

clean:
	rm -f uconsole.img uconsole.img.zip
	rm -rf mnt
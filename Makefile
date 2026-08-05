IMAGE_NAME := phalanx-builder
# The target rootfs is arm64, so build in an arm64 container: on Apple Silicon
# and arm64 CI runners the chroot then runs natively (no qemu, no binfmt).
PLATFORM   := linux/arm64
# Scratch space for the raw multi-GB image. Keeping it in a Docker volume
# instead of the bind mount keeps sparse files sparse and the I/O fast; only
# the finished .img.xz is written back to ./build.
WORK_VOLUME := phalanx-work

DOCKER_RUN := docker run --rm --privileged \
	--platform $(PLATFORM) \
	-v $(PWD):/build \
	-v $(WORK_VOLUME):/work \
	-e WORK_DIR=/work \
	$(IMAGE_NAME)

.PHONY: build build-docker shell clean distclean

build-docker:
	docker build --platform $(PLATFORM) -t $(IMAGE_NAME) .

build: build-docker
	$(DOCKER_RUN) ./scripts/build.sh

# Interactive builder shell, handy for poking at the image by hand.
shell: build-docker
	docker run --rm -it --privileged \
		--platform $(PLATFORM) \
		-v $(PWD):/build \
		-v $(WORK_VOLUME):/work \
		-e WORK_DIR=/work \
		$(IMAGE_NAME) \
		/bin/bash

# Drop build output and scratch space, keep the downloaded base image.
clean:
	rm -f build/phalanx-os.img build/phalanx-os.img.xz
	-docker volume rm $(WORK_VOLUME)

# Drop everything, including the ~520 MB base image download.
distclean: clean
	rm -rf build

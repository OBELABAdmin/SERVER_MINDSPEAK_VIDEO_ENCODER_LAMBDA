.PHONY: build

build:
	aws ecr get-login-password --region ap-northeast-2 | docker login --username AWS --password-stdin 017009122839.dkr.ecr.ap-northeast-2.amazonaws.com
	#docker buildx create --use
	#docker run --privileged --rm tonistiigi/binfmt --install all
	docker buildx build --no-cache --platform linux/arm64 -t 017009122839.dkr.ecr.ap-northeast-2.amazonaws.com/mindspeak/video-encoder:latest . --push --provenance=false
	aws lambda update-function-code --function-name "arn:aws:lambda:ap-northeast-2:017009122839:function:MINDSPEAK_VIDEO_ENCODER" --image-uri "017009122839.dkr.ecr.ap-northeast-2.amazonaws.com/mindspeak/video-encoder:latest"
	@echo "[✔️] Build complete!"
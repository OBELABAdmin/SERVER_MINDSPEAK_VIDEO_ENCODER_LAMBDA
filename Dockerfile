FROM public.ecr.aws/lambda/python:3.13-arm64

RUN dnf -y install tar xz && dnf clean all
RUN curl -L https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-arm64-static.tar.xz -o /tmp/ffmpeg.tar.xz \
 && mkdir -p /opt/ffmpeg \
 && tar -xJf /tmp/ffmpeg.tar.xz -C /opt/ffmpeg --strip-components=1 \
 && ln -s /opt/ffmpeg/ffmpeg /usr/local/bin/ffmpeg \
 && ln -s /opt/ffmpeg/ffprobe /usr/local/bin/ffprobe \
 && rm -rf /tmp/*

COPY ./requirements.txt /requirements.txt

RUN pip install --no-cache-dir --upgrade -r /requirements.txt

COPY ./main.py ${LAMBDA_TASK_ROOT}

COPY ./video_bg_0922revised.png ${LAMBDA_TASK_ROOT}

CMD ["main.handler"]
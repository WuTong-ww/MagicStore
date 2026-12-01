FROM modelscope-registry.cn-beijing.cr.aliyuncs.com/modelscope-repo/python:3.10

WORKDIR /home/user/app
COPY requirements.txt ./
RUN python -m pip install --no-cache-dir -r requirements.txt
COPY server ./server
COPY data ./data
COPY site ./site

ENV MAGIC_AI_STATE_DIR=/mnt/workspace/magicstore-ai
EXPOSE 7860
ENTRYPOINT ["python", "-B", "-u", "-m", "server.web_app"]

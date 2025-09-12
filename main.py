
import logging
import json
import os
import boto3
import numpy as np
from io import BytesIO
import urllib.parse
from pyobelab import BrainMaps

logger = logging.getLogger()
logger.setLevel(logging.INFO)

module = BrainMaps()
s3_client = boto3.client(
    's3',
    aws_access_key_id=os.getenv('LMABDA_AWS_ACCESS_KEY_ID'),
    aws_secret_access_key=os.getenv('LMABDA_AWS_SECRET_ACCESS_KEY'))

def handler(event, context):
    logger.info(json.dumps(event))
    bucket = event['Records'][0]['s3']['bucket']['name']
    key = urllib.parse.unquote_plus(event['Records'][0]['s3']['object']['key'], encoding='utf-8')
    uuid, _ = os.path.splitext(os.path.basename(key))
    logger.info('Read Data...')
    buffer = BytesIO(s3_client.get_object(Bucket=bucket, Key=key)["Body"].read())
    buffer.seek(0)
    data = np.load(buffer)
    logger.info(f'# frames: {len(data)}')
    for i in range(len(data)):
        module.plot(device='NIRSIT' if data.shape[1]==48 else 'NLA', value=data[i,:], clim=[-0.4,0.4], type="visual")
        module.saveas(f"/tmp/frame_{i:04d}.png")
    logger.info("Encode as Video...")
    os.system("ffmpeg -framerate 8 -i /tmp/frame_%04d.png -c:v libx264 -pix_fmt yuv420p /tmp/brain_video.mp4")
    logger.info("Upload Video...")
    with open("/tmp/brain_video.mp4", "rb") as f:
        s3_client.upload_fileobj(f, bucket, f"source/{uuid}/brain_video.mp4")
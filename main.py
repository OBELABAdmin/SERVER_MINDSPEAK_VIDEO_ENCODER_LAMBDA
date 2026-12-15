
import logging
import json
import os
import glob
import boto3
import numpy as np
from io import BytesIO
from PIL import Image
from base64 import b64encode
import requests
from pyobelab import BrainMaps

logger = logging.getLogger()
logger.setLevel(logging.INFO)

module = BrainMaps()
s3_client = boto3.client(
    's3',
    aws_access_key_id=os.getenv('LMABDA_AWS_ACCESS_KEY_ID'),
    aws_secret_access_key=os.getenv('LMABDA_AWS_SECRET_ACCESS_KEY'))
bg = Image.open("./video_bg_0922revised.png").convert("RGBA")

def get_client_encode():
    client_id = os.environ.get('CLIENT_ID')
    client_secret = os.environ.get('CLIENT_SECRET')
    client_code = b64encode((client_id + ':' + client_secret).encode('ascii'))
    return client_code.decode('ascii')

def post_result(uuid, is_result, messages):
    response = requests.post(url=f"{os.environ['SERVER_URL_PREFIX']}/v1/task/result/vft-video", headers={'Authorization': 'Basic ' + get_client_encode()}, data={"uuid": uuid, "is_result": is_result, "messages": messages})
    logger.info(f'vft-video callback uuid={uuid} is_result={is_result} status_code={response.status_code}')

def handler(event, context):
    logger.info(json.dumps(event))
    bucket = event['bucket']
    key = event['key']
    uuid = os.path.split(os.path.split(key)[0])[-1]
    logger.info(f'uuid: {uuid}')
    logger.info('Read Data...')
    try:
        buffer = BytesIO(s3_client.get_object(Bucket=bucket, Key=key)["Body"].read())
        buffer.seek(0)
        data = np.loadtxt(buffer, delimiter=',')
        logger.info(f'# frames: {len(data)}')
        for i in range(len(data)):
            img = module.plot(device='NIRSIT' if data.shape[1]==48 else 'NLA', value=data[i,:], clim=[-0.4,0.4], type="visual")
            brain = Image.fromarray(img).convert("RGBA").resize((500,475))
            ow,oh = bg.size
            nw,nh = brain.size
            canvas = Image.new("RGBA", (ow, oh), (0, 0, 0, 0))
            ox = (ow - nw) // 2
            canvas.paste(brain, (ox, 122), brain)
            combined_image = Image.alpha_composite(bg, canvas)
            combined_image.save(f"/tmp/{uuid}_frame_{i:04d}.png")
        logger.info("Encode as Video...")
        os.system(f"ffmpeg -framerate 1 -i /tmp/{uuid}_frame_%04d.png -c:v libx264 -pix_fmt yuv420p /tmp/{uuid}_brain_video.mp4")
        logger.info("Upload Video...")
        with open(f"/tmp/{uuid}_brain_video.mp4", "rb") as f:
            s3_client.upload_fileobj(f, bucket, f"source/{uuid}/brain_video.mp4")
        files_to_delete = glob.glob(f"/tmp/{uuid}_frame_*.png")
        for d in files_to_delete:
            os.remove(d)
        os.remove(f"/tmp/{uuid}_brain_video.mp4")

        post_result(uuid, True, f"source/{uuid}/brain_video.mp4")

    except Exception as e:
        logger.exception(e)
        post_result(uuid, False, str(e))

        

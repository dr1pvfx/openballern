"""Synthetic rider for VoiceChatTests.testLoopbackMedia. See Server/README.md."""

import os
import asyncio
import logging
from urllib.parse import urlsplit
import aiohttp
from livekit import rtc

# A failed signaling URL can include a private join token.
logging.disable(logging.CRITICAL)


def local_url(url):
    u = urlsplit(url)
    return (
        u.hostname in ("127.0.0.1", "localhost", "::1")
        and u.scheme in ("http", "https", "ws", "wss")
        and not u.username
        and not u.password
    )


async def send(ws):
    loop = asyncio.get_running_loop()
    room = rtc.Room()
    ticket = loop.create_future()
    ids = set()
    tick = dict(
        type="tick",
        distance=0,
        speed=0,
        soloSpeed=0,
        watts=0,
        rpm=0,
        ascent=0,
        bike="terraRace",
        color=0x44AABB,
        paused=False,
        voice=True,
    )

    async def ticks():
        n = 0
        while True:
            await ws.send_json(dict(tick, voiceToken=(not ticket.done() and n % 20 == 0)))
            n += 1
            await asyncio.sleep(0.25)

    def permissions():
        room.local_participant.set_track_subscription_permissions(
            allow_all_participants=False,
            participant_permissions=[
                rtc.ParticipantTrackPermission(participant_identity=i, allow_all=True) for i in ids
            ],
        )
        print(f"Nearby listeners: {len(ids)}")

    async def receive():
        nonlocal ids
        while True:
            msg = await ws.receive_json(timeout=4)
            if msg["type"] == "voice" and not ticket.done():
                ticket.set_result(msg)
            elif msg["type"] == "state":
                if not msg.get("voiceAvailable"):
                    raise RuntimeError("no voice configuration")
                updated = {r["voiceID"] for r in msg["riders"] if "voiceID" in r}
                if updated != ids:
                    ids = updated
                    if room.isconnected():
                        permissions()

    async def publish():
        t = await asyncio.wait_for(ticket, 10)
        if not local_url(t["url"]):
            raise ValueError("refusing a non-loopback media server")
        await room.connect(t["url"], t["token"], rtc.RoomOptions(auto_subscribe=False))
        permissions()
        audio = rtc.AudioSource(48000, 1, queue_size_ms=80)
        video = rtc.VideoSource(640, 360)
        atrack = rtc.LocalAudioTrack.create_audio_track("silent", audio)
        vtrack = rtc.LocalVideoTrack.create_video_track("solid", video)
        await room.local_participant.publish_track(
            atrack, rtc.TrackPublishOptions(source=rtc.TrackSource.SOURCE_MICROPHONE, dtx=False)
        )
        await room.local_participant.publish_track(
            vtrack,
            rtc.TrackPublishOptions(
                source=rtc.TrackSource.SOURCE_CAMERA,
                simulcast=False,
                video_codec=rtc.VideoCodec.VP8,
                video_encoding=rtc.VideoEncoding(max_framerate=30, max_bitrate=500000),
            ),
        )
        silent = rtc.AudioFrame.create(48000, 1, 960)
        colors = [
            rtc.VideoFrame(640, 360, rtc.VideoBufferType.RGBA, bytearray(p) * 640 * 360)
            for p in ([0, 171, 211, 255], [0, 177, 216, 255])
        ]
        start = loop.time()
        print("Ready with a silent microphone and 640x360 camera at 30 fps", flush=True)

        async def frames(rate, emit):
            index = 0
            while index < rate * 120:
                await asyncio.sleep(max(0, start + index / rate - loop.time()))
                await emit(index)
                index += 1

        async def audio_frame(index):
            await audio.capture_frame(silent)

        async def video_frame(index):
            video.capture_frame(colors[index % 2])

        await asyncio.gather(frames(50, audio_frame), frames(30, video_frame))
        await audio.aclose()
        await video.aclose()

    try:
        async with asyncio.TaskGroup() as tg:
            t = tg.create_task(ticks())
            r = tg.create_task(receive())
            await publish()
            t.cancel()
            r.cancel()
    finally:
        await room.disconnect()
    await ws.send_json({"type": "finish"})


async def run():
    base = os.environ["OPENZWIFT_TEST_SERVER"].rstrip("/")
    code = os.environ["OPENZWIFT_TEST_VOICE_ROOM"].upper()
    if not local_url(base) or urlsplit(base).hostname != "127.0.0.1":
        raise ValueError("refusing a non-loopback game server")
    async with aiohttp.ClientSession() as session:
        async with session.post(base + "/v1/guest", json={}, allow_redirects=False) as response:
            response.raise_for_status()
            guest = await response.json()
        async with session.ws_connect(
            base + "/v1/ride",
            params=dict(world="azure", room=code, demo="1"),
            headers={"Authorization": "Bearer " + guest["token"]},
        ) as ws:
            await send(ws)


if __name__ == "__main__":
    try:
        asyncio.run(run())
    except Exception as exc:
        # Never print the token or signaling URL from a nested SDK exception.
        while isinstance(exc, ExceptionGroup):
            exc = exc.exceptions[0]
        raise SystemExit(f"Synthetic rider stopped ({type(exc).__name__})") from None

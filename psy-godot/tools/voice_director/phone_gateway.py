"""Public side of real telephone calls: the only port a tunnel should expose.

    POST /twilio/status/<token>          Twilio call status callbacks       (signed)
    POST /twilio/action/<token>          <Connect action> when the relay ends (signed)
    GET  /twilio/relay/<token>           ConversationRelay WebSocket         (signed handshake)
    GET  /twilio/audio/<token>/<id>.wav  the caller's Gemini audio, short-lived random URL

Every request except audio must carry a valid X-Twilio-Signature, checked
with the official SDK's RequestValidator against the public URL Twilio used
(PHONE_PUBLIC_URL + path for HTTP, the exact wss:// URL from the TwiML with no
parameters for the WebSocket). Anything else is a 404. The game's control API
(127.0.0.1:8766) is a different port and must never be tunnelled.

Runs on its own asyncio loop in a background thread (aiohttp comes with the
twilio SDK). The ConversationRelay logic itself is phone.RelaySession.
"""

from __future__ import annotations

import asyncio
import json
import logging
import re
import threading

from aiohttp import WSMsgType, web

from phone import PhoneService, TwilioProvider, scrub

log = logging.getLogger("voice_director.gateway")

TOKEN = r"[A-Za-z0-9_-]{16,64}"
AUDIO_ID = re.compile(r"^[A-Za-z0-9_-]{16,64}$")
MAX_BODY = 32 * 1024
MAX_WS_MESSAGE = 64 * 1024


class AioTransport:
    """Thread-safe sender for one aiohttp WebSocket (used from RelaySession's thread)."""

    def __init__(self, ws: web.WebSocketResponse, loop: asyncio.AbstractEventLoop):
        self.ws = ws
        self.loop = loop

    def send(self, msg: dict) -> None:
        if self.ws.closed:
            return
        fut = asyncio.run_coroutine_threadsafe(self.ws.send_str(json.dumps(msg)), self.loop)
        fut.result(timeout=5)

    def close(self, code: int = 1000) -> None:
        if not self.ws.closed:
            asyncio.run_coroutine_threadsafe(self.ws.close(code=code), self.loop)


class PhoneGateway:
    def __init__(self, service: PhoneService, provider: TwilioProvider, host: str = "127.0.0.1", port: int = 8767):
        self.service = service
        self.provider = provider
        self.host = host
        self.port = port
        self.loop: asyncio.AbstractEventLoop | None = None
        self._runner: web.AppRunner | None = None
        self._thread: threading.Thread | None = None
        self._started = threading.Event()
        self.rejected = 0

    # --- signatures -------------------------------------------------------------------
    def _valid(self, url: str, params: dict, signature: str) -> bool:
        if not signature:
            return False
        try:
            return bool(self.provider.validator().validate(url, params, signature))
        except Exception:  # noqa: BLE001
            return False

    def _reject(self, request: web.Request, why: str) -> web.Response:
        self.rejected += 1
        log.warning("gateway: rejected %s %s (%s)", request.method, request.path.split("/")[2] if
                    request.path.count("/") >= 2 else "?", why)
        return web.Response(status=403, text="forbidden")

    # --- handlers ---------------------------------------------------------------------
    async def _form(self, request: web.Request) -> dict | None:
        if (request.content_length or 0) > MAX_BODY:
            return None
        data = await request.post()
        return {k: str(v) for k, v in data.items()}

    async def status(self, request: web.Request) -> web.Response:
        params = await self._form(request)
        if params is None:
            return web.Response(status=413)
        url = self.provider.base + request.path_qs
        if not self._valid(url, params, request.headers.get("X-Twilio-Signature", "")):
            return self._reject(request, "bad signature")
        ok = await asyncio.get_running_loop().run_in_executor(None, self.service.on_status,
                                                              request.match_info["token"], params)
        return web.Response(status=204 if ok else 404)

    async def action(self, request: web.Request) -> web.Response:
        params = await self._form(request)
        if params is None:
            return web.Response(status=413)
        url = self.provider.base + request.path_qs
        if not self._valid(url, params, request.headers.get("X-Twilio-Signature", "")):
            return self._reject(request, "bad signature")
        await asyncio.get_running_loop().run_in_executor(None, self.service.on_action,
                                                         request.match_info["token"], params)
        return web.Response(text='<?xml version="1.0" encoding="UTF-8"?><Response><Hangup/></Response>',
                            content_type="text/xml")

    async def relay(self, request: web.Request) -> web.StreamResponse:
        token = request.match_info["token"]
        sig = request.headers.get("X-Twilio-Signature", "")
        # Twilio signs the handshake with the URL from the TwiML (wss://). The
        # https:// spelling of the same URL is accepted too, in case the scheme
        # is normalised; both need the auth token to forge.
        if not (self._valid(self.provider.ws_base + request.path_qs, {}, sig)
                or self._valid(self.provider.base + request.path_qs, {}, sig)):
            return self._reject(request, "bad signature")
        call = self.service.call_by_token(token)
        if call is None or call.relay is not None:
            return web.Response(status=404)
        ws = web.WebSocketResponse(heartbeat=30.0, max_msg_size=MAX_WS_MESSAGE)
        await ws.prepare(request)
        loop = asyncio.get_running_loop()
        session = self.service.open_session(token, AioTransport(ws, loop))
        if session is None:
            await ws.close(code=1008)
            return ws
        try:
            async for msg in ws:
                if msg.type == WSMsgType.TEXT:
                    try:
                        obj = json.loads(msg.data)
                    except ValueError:
                        continue
                    session.feed(obj)
                elif msg.type in (WSMsgType.ERROR, WSMsgType.CLOSE):
                    break
        except Exception as e:  # noqa: BLE001
            log.warning("gateway: websocket error: %s", scrub(e))
        finally:
            session.transport_closed()
        return ws

    async def audio(self, request: web.Request) -> web.Response:
        aid = request.match_info["aid"]
        if not AUDIO_ID.match(aid):
            return web.Response(status=404)
        data = self.service.take_audio(request.match_info["token"], aid)
        if data is None:
            return web.Response(status=404)
        return web.Response(body=data, content_type="audio/wav", headers={"Cache-Control": "no-store"})

    def app(self) -> web.Application:
        app = web.Application(client_max_size=MAX_BODY)
        app.router.add_post(f"/twilio/status/{{token:{TOKEN}}}", self.status)
        app.router.add_post(f"/twilio/action/{{token:{TOKEN}}}", self.action)
        app.router.add_get(f"/twilio/relay/{{token:{TOKEN}}}", self.relay)
        app.router.add_get(f"/twilio/audio/{{token:{TOKEN}}}/{{aid:[A-Za-z0-9_-]+}}.wav", self.audio)
        return app

    # --- lifecycle --------------------------------------------------------------------
    def start(self) -> None:
        self._thread = threading.Thread(target=self._serve, name="phone-gateway", daemon=True)
        self._thread.start()
        if not self._started.wait(10):
            raise RuntimeError("phone gateway did not start")

    def _serve(self) -> None:
        self.loop = asyncio.new_event_loop()
        asyncio.set_event_loop(self.loop)

        async def boot():
            self._runner = web.AppRunner(self.app(), access_log=None)
            await self._runner.setup()
            site = web.TCPSite(self._runner, self.host, self.port)
            await site.start()
            sockets = getattr(site._server, "sockets", None) or []  # noqa: SLF001 - actual port for port=0
            if sockets:
                self.port = sockets[0].getsockname()[1]
        self.loop.run_until_complete(boot())
        self._started.set()
        self.loop.run_forever()

    def stop(self) -> None:
        if self.loop is None:
            return

        async def down():
            if self._runner:
                await self._runner.cleanup()
        try:
            asyncio.run_coroutine_threadsafe(down(), self.loop).result(timeout=5)
        except Exception:  # noqa: BLE001
            pass
        self.loop.call_soon_threadsafe(self.loop.stop)

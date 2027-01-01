"""HTTP CONNECT bridge to Xolotl's forward proxy.

Antigravity can take a proxy only from HTTPS_PROXY, where the client key would sit in its environment. It uses this
bridge instead: each CONNECT goes on to Xolotl over TLS with the key added, and then the bytes are copied both ways.
"""

import asyncio
import base64
import contextlib
import os
import re
import signal
import ssl
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader

_loader = SourceFileLoader("xolotl_api_key", "/opt/xolotl-client/xolotl-api-key")
_module = module_from_spec(spec_from_loader(_loader.name, _loader))
_loader.exec_module(_module)
read_key = _module.read_key

LISTEN = os.environ["BRIDGE_LISTEN"]
PORT = int(os.environ["BRIDGE_PORT"])
UPSTREAM_HOST, UPSTREAM_PORT = os.environ["BRIDGE_UPSTREAM"].rsplit(":", 1)
TARGET = re.compile(r"(?:[A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\]):[0-9]{1,5}")
MAX_HEAD = 16 * 1024
TIMEOUT = 15
IDLE = 10


def answer(status, reason):
    return f"HTTP/1.1 {status} {reason}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".encode()


async def read_head(reader):
    return await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), TIMEOUT)


async def open_tunnel(target, context):
    """Return Xolotl's status and, when it is 200, the open streams."""
    key = await asyncio.to_thread(read_key)
    reader, writer = await asyncio.wait_for(
        asyncio.open_connection(UPSTREAM_HOST, int(UPSTREAM_PORT), ssl=context, limit=MAX_HEAD), TIMEOUT
    )
    try:
        login = base64.b64encode(f"agy:{key}".encode()).decode()
        writer.write(
            f"CONNECT {target} HTTP/1.1\r\nHost: {target}\r\nProxy-Authorization: Basic {login}\r\n\r\n".encode()
        )
        await writer.drain()
        status = int((await read_head(reader)).split(b" ", 2)[1])
    except BaseException:
        writer.close()
        raise
    if status != 200:
        writer.close()
    return status, reader, writer


async def copy(reader, writer, progress):
    with contextlib.suppress(OSError):
        while data := await reader.read(64 * 1024):
            writer.write(data)
            await writer.drain()
            progress.set()


async def relay(reader, writer, up_reader, upstream):
    progress = asyncio.Event()
    tasks = [
        asyncio.create_task(copy(reader, upstream, progress)),
        asyncio.create_task(copy(up_reader, writer, progress)),
    ]
    try:
        _, rest = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        # When one side ends, the other goes on for as long as its data moves. The end itself cannot be passed on to
        # Xolotl alone, because asyncio's TLS streams close both ways at once.
        while rest:
            progress.clear()
            _, rest = await asyncio.wait(rest, timeout=IDLE)
            if not progress.is_set():
                break
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


async def close(stream):
    stream.close()
    try:
        await asyncio.wait_for(stream.wait_closed(), 5)
    except (OSError, TimeoutError):
        # Closing waits for buffered data, which a peer that stopped reading never takes.
        stream.transport.abort()


async def handle(reader, writer, context):
    upstream = None
    try:
        try:
            method, target, _ = (await read_head(reader)).split(b"\r\n", 1)[0].decode("latin-1").split(" ")
        except (ValueError, TimeoutError, asyncio.LimitOverrunError):
            writer.write(answer(400, "Bad Request"))
            return
        except asyncio.IncompleteReadError:
            return
        if method != "CONNECT":
            writer.write(answer(405, "Method Not Allowed"))
            return
        if not TARGET.fullmatch(target):
            writer.write(answer(400, "Bad Request"))
            return
        try:
            status, up_reader, upstream = await open_tunnel(target, context)
        except Exception as error:  # Any failure to reach Xolotl is a bad gateway to the client.
            print(f"{target}: {type(error).__name__}: {error}", flush=True)
            writer.write(answer(502, "Bad Gateway"))
            return
        if status != 200:
            print(f"{target}: Xolotl answered {status}", flush=True)
            # 407 would make the client ask for a login that it cannot give.
            writer.write(answer(502 if status == 407 else status, "Refused by Xolotl"))
            return
        writer.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        await relay(reader, writer, up_reader, upstream)
    except OSError:
        pass
    finally:
        for stream in (upstream, writer):
            if stream is not None:
                await close(stream)


async def main():
    context = ssl.create_default_context()
    # Only the address on the project's own network. On the overlay, any container could use the bridge without a key.
    server = await asyncio.start_server(
        lambda reader, writer: handle(reader, writer, context), LISTEN, PORT, limit=MAX_HEAD
    )
    stop = asyncio.Event()
    for name in (signal.SIGINT, signal.SIGTERM):
        asyncio.get_running_loop().add_signal_handler(name, stop.set)
    print(f"listening on {server.sockets[0].getsockname()[0]}:{PORT}, for {UPSTREAM_HOST}:{UPSTREAM_PORT}", flush=True)
    await stop.wait()
    server.close()


if __name__ == "__main__":
    asyncio.run(main())

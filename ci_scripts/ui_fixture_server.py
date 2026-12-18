#!/usr/bin/env python3
"""Loopback-only, synthetic Subsonic catalog for the authenticated UI listening journey."""
import argparse
import base64
import io
import hashlib
import json
import threading
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

SONG = dict(id="fixture-track", title="Luma Fixture Track", artist="Fixture Artist",
            artistId="fixture-artist", album="Fixture Album", albumId="fixture-album",
            duration=60, suffix="wav", contentType="audio/wav", bitRate=706,
            coverArt="fixture-cover", isDir=False, track=1, samplingRate=44100, channelCount=1)
ALBUM = dict(id="fixture-album", name="Fixture Album", artist="Fixture Artist",
             artistId="fixture-artist", coverArt="fixture-cover", songCount=1, duration=60)
ARTIST = dict(id="fixture-artist", name="Fixture Artist", albumCount=1)
THRILLER = dict(id="fixture-thriller40", name="Thriller 40", artist="Michael Jackson",
                artistId="fixture-michael-jackson", coverArt="fixture-cover", songCount=34, duration=60, year=2022)
THRILLER_TRACK = dict(SONG, id="fixture-thriller40-track", title="Thriller 40 Fixture Track",
                      album=THRILLER["name"], albumId=THRILLER["id"],
                      artist=THRILLER["artist"], artistId=THRILLER["artistId"])
artwork_fixture = False


def timed_lyrics(lang, kind, lines):
    return dict(lang=lang, kind=kind, synced=True, line=[
        dict(start=index * 8000 + 2000, value=value) for index, value in enumerate(lines)
    ])


LYRICS = [
    timed_lyrics("ko", "main", ["함께 노래해", "천천히 걸어가", "다시 만날 거야"]),
    timed_lyrics("en", "translation", ["Sing with me", "Walk slowly", "We'll meet again"]),
    timed_lyrics("ko-Latn", "pronunciation", ["Hamkke noraehae", "Cheoncheonhi georeoga", "Dasi mannal geoya"]),
]
buffer = io.BytesIO()
with wave.open(buffer, "wb") as audio:
    audio.setparams((1, 2, 44100, 0, "NONE", "not compressed"))
    audio.writeframes(b"\0\0" * 44100 * 60)
AUDIO = buffer.getvalue()
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aDXsAAAAASUVORK5CYII=")
lock = threading.Lock()
offline = False
media_requests = 0
hold_empty_lyrics = False
lyrics_release = threading.Event()
lyrics_release.set()
library_release = threading.Event()
library_release.set()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def send(self, body, content_type="application/json", status=200, headers=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_POST(self):
        global offline, media_requests, hold_empty_lyrics
        path = urlparse(self.path).path
        if path not in ("/__offline", "/__reset", "/__hold_empty_lyrics", "/__release_empty_lyrics",
                        "/__hold_library", "/__release_library"):
            self.send(b"{}", status=404)
            return
        with lock:
            if path in ("/__offline", "/__reset"):
                offline = path == "/__offline"
            if path == "/__reset":
                media_requests = 0
                hold_empty_lyrics = False
                lyrics_release.set()
                library_release.set()
            elif path == "/__hold_empty_lyrics":
                hold_empty_lyrics = True
                lyrics_release.clear()
            elif path == "/__release_empty_lyrics":
                lyrics_release.set()
            elif path == "/__hold_library":
                library_release.clear()
            elif path == "/__release_library":
                library_release.set()
        self.send(b"{}")

    def do_GET(self):
        global media_requests
        parsed = urlparse(self.path)
        if parsed.path == "/__state":
            with lock:
                data = dict(offline=offline, mediaRequests=media_requests, artworkFixture=artwork_fixture)
            self.send(json.dumps(data).encode())
            return
        if not parsed.path.startswith("/rest/"):
            self.send(b"{}", status=404)  # Jellyfin discovery must not detect a second server.
            return
        with lock:
            is_offline = offline
            if parsed.path.rsplit("/", 1)[-1].removesuffix(".view") in ("stream", "download"):
                media_requests += 1
        if is_offline:
            self.send(b"{}", status=503)
            return
        endpoint = parsed.path.rsplit("/", 1)[-1].removesuffix(".view")
        query = parse_qs(parsed.query)
        salt = query.get("s", [""])[0]
        token = hashlib.md5(("fixture" + salt).encode()).hexdigest()
        authenticated = query.get("u") == ["fixture"] and (
            query.get("t") == [token] or query.get("p", [""])[0] in ("fixture", "enc:66697874757265"))
        if not authenticated:
            self.send(json.dumps({"subsonic-response": {"status": "failed", "version": "1.16.1",
                "error": {"code": 40, "message": "Wrong username or password"}}}).encode())
            return
        if endpoint == "getArtists":
            library_release.wait(timeout=25)
        if endpoint in ("stream", "download"):
            start, end = 0, len(AUDIO) - 1
            requested = self.headers.get("Range", "")
            if requested.startswith("bytes="):
                first, last = requested[6:].split("-", 1)
                start = int(first or 0)
                end = min(end, int(last or end))
            headers = {"Accept-Ranges": "bytes"}
            if requested:
                headers["Content-Range"] = f"bytes {start}-{end}/{len(AUDIO)}"
            self.send(AUDIO[start:end + 1], "audio/wav", 206 if requested else 200, headers)
            return
        if endpoint == "getCoverArt":
            self.send(PNG, "image/png")
            return
        envelope = dict(status="ok", version="1.16.1", type="navidrome", serverVersion="fixture", openSubsonic=True)
        values = {
            "getOpenSubsonicExtensions": {"openSubsonicExtensions": []},
            "getArtists": {"artists": {"index": [{"name": "F", "artist": [ARTIST]}]}},
            "getArtist": {"artist": dict(ARTIST, album=[ALBUM])},
            "getAlbum": {"album": dict(ALBUM, song=[SONG])},
            "getSong": {"song": SONG},
            "getPlaylists": {"playlists": {"playlist": []}},
            "getStarred2": {"starred2": {}},
            "getScanStatus": {"scanStatus": {"scanning": False, "count": 1}},
            "getRandomSongs": {"randomSongs": {"song": [SONG]}},
            "getGenres": {"genres": {"genre": []}},
            "getInternetRadioStations": {"internetRadioStations": {}},
            "getLyricsBySongId": {"lyricsList": {"structuredLyrics": LYRICS}},
            "getUser": {"user": {"username": "fixture", "streamRole": True, "downloadRole": True}},
        }
        if endpoint == "getAlbum" and artwork_fixture and query.get("id") == [THRILLER["id"]]:
            envelope["album"] = dict(THRILLER, song=[THRILLER_TRACK])
        elif endpoint == "search3":
            offset = int(query.get("songOffset", ["0"])[0])
            album_offset = int(query.get("albumOffset", ["0"])[0])
            artist_offset = int(query.get("artistOffset", ["0"])[0])
            term = query.get("query", [""])[0].casefold()
            should_return_thriller = artwork_fixture and "thriller" in term and album_offset == 0
            should_return_artist = term == "fixture artist" and artist_offset == 0
            envelope["searchResult3"] = {"song": [SONG] if offset == 0 else [],
                                         "album": [THRILLER] if should_return_thriller else [],
                                         "artist": [ARTIST] if should_return_artist else []}
        elif endpoint in ("getAlbumList", "getAlbumList2"):
            key = "albumList2" if endpoint.endswith("2") else "albumList"
            envelope[key] = {"album": [ALBUM] if int(query.get("offset", ["0"])[0]) == 0 else []}
        elif endpoint == "getLyricsBySongId" and hold_empty_lyrics:
            lyrics_release.wait(timeout=12)
            envelope["lyricsList"] = {"structuredLyrics": []}
        else:
            envelope.update(values.get(endpoint, {}))
        self.send(json.dumps({"subsonic-response": envelope}).encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--apple-artwork-fixture", action="store_true")
    args = parser.parse_args()
    artwork_fixture = args.apple_artwork_fixture
    ThreadingHTTPServer(("127.0.0.1", args.port), Handler).serve_forever()

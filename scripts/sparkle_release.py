#!/usr/bin/env python3
"""Signs Oat updates for Sparkle and writes the appcast it reads.

The private key is OAT_SPARKLE_KEY: 32 random bytes, base64 (an Ed25519
seed; see scripts/setup-release-keys.sh). Sparkle checks every download
against the public key built into the app, so only builds signed with this
key install.

    sparkle_release.py public-key
        Prints the public key to build into the app (SUPublicEDKey).

    sparkle_release.py appcast --archive Oat-0.3.0.zip --version 0.3.0 \\
        --build 41 --url https://…/Oat-0.3.0.zip --out appcast.xml
        Signs the archive and writes a one-item appcast, then reads it back
        and verifies the signature the way Sparkle does.

Needs the `cryptography` package.
"""
import argparse
import base64
import email.utils
import os
import sys
import xml.etree.ElementTree as ET

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
MINIMUM_MACOS = "14.0"


def private_key():
    raw = os.environ.get("OAT_SPARKLE_KEY", "").strip()
    if not raw:
        sys.exit("OAT_SPARKLE_KEY is not set")
    try:
        seed = base64.b64decode(raw, validate=True)
    except ValueError:
        sys.exit("OAT_SPARKLE_KEY is not base64")
    if len(seed) != 32:
        sys.exit(f"OAT_SPARKLE_KEY must be 32 bytes, base64; it is {len(seed)} bytes")
    return Ed25519PrivateKey.from_private_bytes(seed)


def public_key_b64(key):
    raw = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return base64.b64encode(raw).decode()


def appcast(archive, version, build, url, key):
    data = open(archive, "rb").read()
    signature = base64.b64encode(key.sign(data)).decode()
    ET.register_namespace("sparkle", SPARKLE)
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Oat"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Oat {version}"
    ET.SubElement(item, "pubDate").text = email.utils.formatdate(usegmt=True)
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = str(build)
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = MINIMUM_MACOS
    ET.SubElement(item, "enclosure", {
        "url": url,
        "length": str(len(data)),
        "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    })
    ET.indent(rss)
    return ET.tostring(rss, encoding="unicode", xml_declaration=True) + "\n"


def verify(xml_text, archive, public_b64):
    """Reads the appcast back as Sparkle would and checks the download."""
    item = ET.fromstring(xml_text).find("channel/item")
    enclosure = item.find("enclosure")
    data = open(archive, "rb").read()
    if int(enclosure.get("length")) != len(data):
        sys.exit("appcast length doesn't match the archive")
    signature = base64.b64decode(enclosure.get(f"{{{SPARKLE}}}edSignature"))
    public = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_b64))
    try:
        public.verify(signature, data)
    except InvalidSignature:
        sys.exit("appcast signature doesn't verify")
    if not item.findtext(f"{{{SPARKLE}}}version"):
        sys.exit("appcast has no build number")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("public-key")
    cast = sub.add_parser("appcast")
    cast.add_argument("--archive", required=True)
    cast.add_argument("--version", required=True)
    cast.add_argument("--build", required=True, type=int)
    cast.add_argument("--url", required=True)
    cast.add_argument("--out", required=True)
    args = parser.parse_args(argv)

    key = private_key()
    if args.command == "public-key":
        print(public_key_b64(key))
        return
    xml_text = appcast(args.archive, args.version, args.build, args.url, key)
    verify(xml_text, args.archive, public_key_b64(key))
    with open(args.out, "w") as f:
        f.write(xml_text)
    print(f"Signed {args.archive} ({os.path.getsize(args.archive)} bytes) into {args.out}")


if __name__ == "__main__":
    main()

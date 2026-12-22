#!/usr/bin/env python3
"""Create deterministic, synthetic fixtures for DownloadFlow acceptance tests.

Nothing here touches ~/Downloads. All content is fake demo data.
"""
from __future__ import annotations

import binascii
import struct
import zlib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "fixtures"
FIXTURES.mkdir(exist_ok=True)

ZIP_DATE = (2026, 12, 1, 9, 0, 0)

Q4_CSV = """month,revenue_usd,orders,refunds
2026-07,98400,812,11
2026-08,104250,867,9
2026-09,117900,934,13
2026-10,128400,1042,18
2026-11,141750,1168,14
2026-12,153600,1251,16
""".encode("utf-8")

REGION_CSV = """region,share_pct,q4_revenue_usd,growth_yoy_pct
North America,41.2,174818,12.4
Europe,28.7,121783,18.9
Asia Pacific,21.5,91236,24.1
Latin America,8.6,36491,9.8
""".encode("utf-8")

METRICS_CSV = """week,active_users,conversion_pct,churn_pct
2026-W46,18420,4.8,2.1
2026-W47,19105,5.0,2.0
2026-W48,19877,5.2,1.9
2026-W49,20431,5.4,1.8
2026-W50,21308,5.6,1.7
""".encode("utf-8")


def make_pdf(title: str, lines: list[str]) -> bytes:
    """Build a tiny valid single-page PDF with correct xref offsets."""
    def esc(text: str) -> str:
        return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")

    content_ops = ["BT", "/F1 20 Tf", "72 760 Td", f"({esc(title)}) Tj", "/F1 11 Tf"]
    for line in lines:
        content_ops.append("0 -24 Td")
        content_ops.append(f"({esc(line)}) Tj")
    content_ops.append("ET")
    stream = "\n".join(content_ops).encode("latin-1")

    objects: list[bytes] = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
    ]

    output = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = [0]
    for index, obj in enumerate(objects, start=1):
        offsets.append(len(output))
        output += f"{index} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref_at = len(output)
    output += f"xref\n0 {len(objects) + 1}\n".encode()
    output += b"0000000000 65535 f \n"
    for offset in offsets[1:]:
        output += f"{offset:010d} 00000 n \n".encode()
    output += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref_at}\n%%EOF\n".encode()
    return bytes(output)


def make_png(width: int, height: int) -> bytes:
    """Build a valid RGB PNG without external image libraries."""
    def chunk(kind: bytes, data: bytes) -> bytes:
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", binascii.crc32(body) & 0xFFFFFFFF)

    rows = bytearray()
    for y in range(height):
        rows.append(0)  # filter: none
        for x in range(width):
            if (x // 40 + y // 40) % 2 == 0:
                r, g, b = 24, 104, 214
            else:
                r, g, b = 245, 247, 250
            if abs(x - width // 2) < 36 and abs(y - height // 2) < 36:
                r, g, b = 250, 190, 40
            rows += bytes((r, g, b))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b"")


def zip_entry(name: str, mode: int = 0o100644, is_dir: bool = False) -> zipfile.ZipInfo:
    info = zipfile.ZipInfo(name, date_time=ZIP_DATE)
    info.create_system = 3
    info.external_attr = (mode & 0xFFFF) << 16
    if is_dir:
        info.external_attr |= 0x10
    info.compress_type = zipfile.ZIP_DEFLATED
    return info


def write_zip(path: Path, entries: list[tuple[str, bytes, int]], compression: int = zipfile.ZIP_DEFLATED) -> None:
    with zipfile.ZipFile(path, "w", compression=compression) as archive:
        for name, data, mode in entries:
            info = zip_entry(name, mode, is_dir=name.endswith("/"))
            info.compress_type = compression
            archive.writestr(info, data)


def main() -> None:
    methodology_pdf = make_pdf(
        "Q4 2026 Analytics Methodology",
        [
            "Demo fixture generated for DownloadFlow acceptance testing.",
            "Figures in this archive are synthetic and contain no real customer data.",
            "ZIP entry: docs/methodology.pdf",
        ],
    )
    invoice_pdf = make_pdf(
        "Synthetic Invoice DF-2026-0142",
        [
            "DownloadFlow test fixture - not a real invoice.",
            "Amount: USD 42.00",
            "Status: PAID (demo only)",
        ],
    )
    chart_png = make_png(480, 270)
    snapshot_png = make_png(640, 360)

    (FIXTURES / "invoice.pdf").write_bytes(invoice_pdf)
    (FIXTURES / "metrics.csv").write_bytes(METRICS_CSV)
    (FIXTURES / "snapshot.png").write_bytes(snapshot_png)

    write_zip(
        FIXTURES / "analytics-q4.zip",
        [
            ("reports/", b"", 0o040755),
            ("reports/q4_summary.csv", Q4_CSV, 0o100644),
            ("reports/region_breakdown.csv", REGION_CSV, 0o100644),
            ("docs/", b"", 0o040755),
            ("docs/methodology.pdf", methodology_pdf, 0o100644),
            ("images/", b"", 0o040755),
            ("images/sales_by_region.png", chart_png, 0o100644),
            ("README.txt", b"DownloadFlow synthetic acceptance fixture.\nAll data is fake.\n", 0o100644),
        ],
    )

    # Security fixtures: these must never write outside the extraction cache.
    write_zip(
        FIXTURES / "malicious-traversal.zip",
        [
            ("../escape.txt", b"must not be extracted\n", 0o100644),
            ("safe.txt", b"safe content\n", 0o100644),
        ],
    )
    write_zip(
        FIXTURES / "malicious-absolute.zip",
        [
            ("/tmp/downloadflow-escape.txt", b"must not be extracted\n", 0o100644),
            ("safe.txt", b"safe content\n", 0o100644),
        ],
    )
    write_zip(
        FIXTURES / "malicious-symlink.zip",
        [
            ("link-to-hosts", b"/etc/hosts", 0o120777),
            ("safe.txt", b"safe content\n", 0o100644),
        ],
    )
    write_zip(
        FIXTURES / "malicious-duplicate.zip",
        [
            ("duplicate.txt", b"first copy\n", 0o100644),
            ("duplicate.txt", b"second copy\n", 0o100644),
        ],
    )
    write_zip(
        FIXTURES / "corrupt-crc.zip",
        [
            ("note.txt", b"downloadflow-corrupt-me", 0o100644),
        ],
        compression=zipfile.ZIP_STORED,
    )
    raw = bytearray((FIXTURES / "corrupt-crc.zip").read_bytes())
    index = raw.find(b"downloadflow-corrupt-me")
    if index < 0:
        raise RuntimeError("could not locate stored payload for CRC corruption")
    raw[index + len(b"downloadflow-corrupt")] ^= 0x01
    (FIXTURES / "corrupt-crc.zip").write_bytes(bytes(raw))

    print(f"Wrote fixtures to {FIXTURES}")
    for path in sorted(FIXTURES.iterdir()):
        if path.is_file():
            print(f"  {path.name:32s} {path.stat().st_size:>7d} bytes")


if __name__ == "__main__":
    main()

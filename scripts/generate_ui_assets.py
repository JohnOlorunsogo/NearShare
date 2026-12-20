#!/usr/bin/env python3
"""Deterministic enterprise vector, illustration, and Lottie asset generator for Near Share.

All brand logos and spot illustrations are authored on solid plain white (#FFFFFF)
backgrounds for crisp cross-platform rendering and launcher icon generation.
"""

import json
from pathlib import Path
from typing import Any, Dict, List


ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "app" / "assets"
BRAND_DIR = ASSETS / "brand"
ICONS_DIR = ASSETS / "icons"
ILLUST_DIR = ASSETS / "illustrations"
ANIM_DIR = ASSETS / "animations"


def write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content.strip() + "\n", encoding="utf-8")


def generate_brand_svgs() -> None:
    logo_svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="indigoArc" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#6366F1"/>
      <stop offset="55%" stop-color="#4F46E5"/>
      <stop offset="100%" stop-color="#312E81"/>
    </linearGradient>
    <linearGradient id="cyanEmeraldArc" x1="100%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#06B6D4"/>
      <stop offset="55%" stop-color="#0891B2"/>
      <stop offset="100%" stop-color="#10B981"/>
    </linearGradient>
    <linearGradient id="prismBeam" x1="0%" y1="100%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#4F46E5"/>
      <stop offset="50%" stop-color="#06B6D4"/>
      <stop offset="100%" stop-color="#10B981"/>
    </linearGradient>
  </defs>
  <rect width="1024" height="1024" fill="#FFFFFF"/>
  <circle cx="512" cy="512" r="416" fill="none" stroke="#EEF2FF" stroke-width="6"/>
  <circle cx="512" cy="512" r="328" fill="none" stroke="#E0E7FF" stroke-width="4" stroke-dasharray="20 20"/>
  <circle cx="512" cy="512" r="236" fill="#F8FAFC" stroke="#E2E8F0" stroke-width="3"/>
  <path d="M 272 572 A 252 252 0 0 1 572 272" fill="none" stroke="url(#indigoArc)" stroke-width="68" stroke-linecap="round"/>
  <circle cx="272" cy="572" r="48" fill="#4F46E5"/>
  <circle cx="272" cy="572" r="20" fill="#FFFFFF"/>
  <path d="M 752 452 A 252 252 0 0 1 452 752" fill="none" stroke="url(#cyanEmeraldArc)" stroke-width="68" stroke-linecap="round"/>
  <circle cx="752" cy="452" r="48" fill="#0891B2"/>
  <circle cx="752" cy="452" r="20" fill="#FFFFFF"/>
  <path d="M 406 618 L 618 406" stroke="url(#prismBeam)" stroke-width="44" stroke-linecap="round"/>
  <polygon points="674,350 578,370 654,446" fill="#10B981"/>
  <polygon points="350,674 446,654 370,578" fill="#4F46E5"/>
  <g transform="translate(512 512) rotate(45)">
    <rect x="-56" y="-56" width="112" height="112" rx="28" fill="#0F172A"/>
    <rect x="-30" y="-30" width="60" height="60" rx="16" fill="url(#prismBeam)"/>
    <circle cx="0" cy="0" r="12" fill="#FFFFFF"/>
  </g>
</svg>
"""
    write_text(BRAND_DIR / "near_share_logo.svg", logo_svg)


def _icon_plate(inner: str, ring_color: str = "#E2E8F0") -> str:
    return f"""
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">
  <rect x="0" y="0" width="64" height="64" rx="16" fill="#FFFFFF"/>
  <rect x="1" y="1" width="62" height="62" rx="15" fill="none" stroke="{ring_color}" stroke-width="1.5"/>
  {inner}
</svg>
"""


def generate_duotone_icons() -> None:
    icons: Dict[str, str] = {
        "device_mac.svg": _icon_plate(
            """
  <rect x="14" y="17" width="36" height="24" rx="4" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.4"/>
  <path d="M 9 43 L 55 43 L 52 47 L 12 47 Z" fill="#4F46E5"/>
  <circle cx="32" cy="29" r="3" fill="#06B6D4"/>
""",
            "#E0E7FF",
        ),
        "device_iphone.svg": _icon_plate(
            """
  <rect x="20" y="11" width="24" height="42" rx="6" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.4"/>
  <line x1="28" y1="16" x2="36" y2="16" stroke="#4F46E5" stroke-width="2.2" stroke-linecap="round"/>
  <circle cx="32" cy="46" r="2.2" fill="#0891B2"/>
""",
            "#E0E7FF",
        ),
        "device_ipad.svg": _icon_plate(
            """
  <rect x="15" y="11" width="34" height="42" rx="6" fill="#ECFEFF" stroke="#0891B2" stroke-width="2.4"/>
  <circle cx="32" cy="47" r="2" fill="#4F46E5"/>
  <rect x="21" y="17" width="22" height="25" rx="2" fill="#FFFFFF" opacity="0.7"/>
""",
            "#CFFAFE",
        ),
        "device_android.svg": _icon_plate(
            """
  <rect x="19" y="12" width="26" height="40" rx="6" fill="#ECFDF5" stroke="#059669" stroke-width="2.4"/>
  <circle cx="28" cy="23" r="2" fill="#059669"/>
  <circle cx="36" cy="23" r="2" fill="#059669"/>
  <path d="M 25 32 A 7 7 0 0 0 39 32" fill="none" stroke="#10B981" stroke-width="2.2" stroke-linecap="round"/>
""",
            "#D1FAE5",
        ),
        "device_windows.svg": _icon_plate(
            """
  <rect x="12" y="15" width="40" height="26" rx="4" fill="#EFF6FF" stroke="#2563EB" stroke-width="2.4"/>
  <line x1="32" y1="41" x2="32" y2="48" stroke="#2563EB" stroke-width="2.6"/>
  <line x1="23" y1="48" x2="41" y2="48" stroke="#2563EB" stroke-width="2.6" stroke-linecap="round"/>
  <rect x="25" y="22" width="6" height="5" fill="#2563EB"/>
  <rect x="33" y="22" width="6" height="5" fill="#06B6D4"/>
  <rect x="25" y="29" width="6" height="5" fill="#06B6D4"/>
  <rect x="33" y="29" width="6" height="5" fill="#2563EB"/>
""",
            "#DBEAFE",
        ),
        "device_linux.svg": _icon_plate(
            """
  <rect x="13" y="15" width="38" height="34" rx="6" fill="#F8FAFC" stroke="#0F172A" stroke-width="2.4"/>
  <polyline points="21,27 27,32 21,37" fill="none" stroke="#4F46E5" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>
  <line x1="31" y1="37" x2="41" y2="37" stroke="#10B981" stroke-width="2.6" stroke-linecap="round"/>
""",
            "#CBD5E1",
        ),
        "device_generic.svg": _icon_plate(
            """
  <rect x="13" y="16" width="28" height="22" rx="4" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.2"/>
  <rect x="33" y="24" width="18" height="25" rx="4" fill="#ECFEFF" stroke="#0891B2" stroke-width="2.2"/>
  <circle cx="42" cy="44" r="1.8" fill="#0891B2"/>
""",
            "#E0E7FF",
        ),
        "file_image.svg": _icon_plate(
            """
  <rect x="14" y="14" width="36" height="36" rx="7" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.2"/>
  <circle cx="24" cy="24" r="4" fill="#06B6D4"/>
  <path d="M 16 44 L 28 31 L 36 39 L 42 33 L 48 44 Z" fill="#4F46E5"/>
""",
            "#E0E7FF",
        ),
        "file_video.svg": _icon_plate(
            """
  <rect x="13" y="16" width="38" height="32" rx="7" fill="#FFF1F2" stroke="#E11D48" stroke-width="2.2"/>
  <polygon points="28,24 28,40 41,32" fill="#E11D48"/>
""",
            "#FFE4E6",
        ),
        "file_audio.svg": _icon_plate(
            """
  <rect x="14" y="14" width="36" height="36" rx="8" fill="#ECFEFF" stroke="#0891B2" stroke-width="2.2"/>
  <line x1="22" y1="28" x2="22" y2="36" stroke="#0891B2" stroke-width="3" stroke-linecap="round"/>
  <line x1="29" y1="21" x2="29" y2="43" stroke="#4F46E5" stroke-width="3" stroke-linecap="round"/>
  <line x1="36" y1="25" x2="36" y2="39" stroke="#0891B2" stroke-width="3" stroke-linecap="round"/>
  <line x1="43" y1="29" x2="43" y2="35" stroke="#10B981" stroke-width="3" stroke-linecap="round"/>
""",
            "#CFFAFE",
        ),
        "file_pdf.svg": _icon_plate(
            """
  <path d="M 18 12 L 38 12 L 46 20 L 46 52 L 18 52 Z" fill="#FFF1F2" stroke="#E11D48" stroke-width="2.2" stroke-linejoin="round"/>
  <polyline points="38,12 38,20 46,20" fill="none" stroke="#E11D48" stroke-width="2.2" stroke-linejoin="round"/>
  <line x1="24" y1="30" x2="40" y2="30" stroke="#E11D48" stroke-width="2.4" stroke-linecap="round"/>
  <line x1="24" y1="38" x2="36" y2="38" stroke="#FB7185" stroke-width="2.4" stroke-linecap="round"/>
""",
            "#FFE4E6",
        ),
        "file_archive.svg": _icon_plate(
            """
  <rect x="15" y="16" width="34" height="34" rx="6" fill="#FFFBEB" stroke="#D97706" stroke-width="2.2"/>
  <line x1="32" y1="16" x2="32" y2="38" stroke="#D97706" stroke-width="3" stroke-dasharray="3 3"/>
  <rect x="28" y="37" width="8" height="7" rx="2" fill="#D97706"/>
""",
            "#FEF3C7",
        ),
        "file_code.svg": _icon_plate(
            """
  <rect x="14" y="14" width="36" height="36" rx="7" fill="#ECFDF5" stroke="#059669" stroke-width="2.2"/>
  <polyline points="26,26 20,32 26,38" fill="none" stroke="#059669" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
  <polyline points="38,26 44,32 38,38" fill="none" stroke="#059669" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
  <line x1="34" y1="23" x2="30" y2="41" stroke="#10B981" stroke-width="2.2" stroke-linecap="round"/>
""",
            "#D1FAE5",
        ),
        "file_folder.svg": _icon_plate(
            """
  <path d="M 13 20 L 26 20 L 30 24 L 51 24 L 51 47 L 13 47 Z" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.4" stroke-linejoin="round"/>
  <line x1="19" y1="32" x2="45" y2="32" stroke="#818CF8" stroke-width="2" stroke-linecap="round"/>
""",
            "#E0E7FF",
        ),
        "file_doc.svg": _icon_plate(
            """
  <path d="M 18 12 L 38 12 L 46 20 L 46 52 L 18 52 Z" fill="#F8FAFC" stroke="#475569" stroke-width="2.2" stroke-linejoin="round"/>
  <polyline points="38,12 38,20 46,20" fill="none" stroke="#475569" stroke-width="2.2" stroke-linejoin="round"/>
  <line x1="24" y1="29" x2="40" y2="29" stroke="#4F46E5" stroke-width="2.4" stroke-linecap="round"/>
  <line x1="24" y1="36" x2="40" y2="36" stroke="#94A3B8" stroke-width="2.2" stroke-linecap="round"/>
  <line x1="24" y1="43" x2="33" y2="43" stroke="#94A3B8" stroke-width="2.2" stroke-linecap="round"/>
""",
            "#E2E8F0",
        ),
        "shield_blake3.svg": _icon_plate(
            """
  <path d="M 32 11 L 49 18 L 49 32 C 49 43 41 50 32 54 C 23 50 15 43 15 32 L 15 18 Z" fill="#ECFDF5" stroke="#059669" stroke-width="2.4" stroke-linejoin="round"/>
  <polyline points="24,32 30,38 41,26" fill="none" stroke="#059669" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
""",
            "#D1FAE5",
        ),
        "bolt_quic.svg": _icon_plate(
            """
  <circle cx="32" cy="32" r="20" fill="#ECFEFF" stroke="#0891B2" stroke-width="2.2"/>
  <polygon points="35,15 21,34 31,34 29,49 43,30 33,30" fill="#0891B2"/>
""",
            "#CFFAFE",
        ),
        "mesh_direct.svg": _icon_plate(
            """
  <line x1="20" y1="32" x2="44" y2="20" stroke="#4F46E5" stroke-width="2.4"/>
  <line x1="20" y1="32" x2="44" y2="44" stroke="#0891B2" stroke-width="2.4"/>
  <line x1="44" y1="20" x2="44" y2="44" stroke="#10B981" stroke-width="2.4" stroke-dasharray="3 3"/>
  <circle cx="18" cy="32" r="6" fill="#4F46E5"/>
  <circle cx="44" cy="20" r="6" fill="#0891B2"/>
  <circle cx="44" cy="44" r="6" fill="#10B981"/>
""",
            "#E0E7FF",
        ),
    }

    for filename, svg in icons.items():
        write_text(ICONS_DIR / filename, svg)


def generate_illustrations() -> None:
    radar_svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 220" width="360" height="220">
  <defs>
    <linearGradient id="beamGrad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#4F46E5" stop-opacity="0.22"/>
      <stop offset="100%" stop-color="#06B6D4" stop-opacity="0.02"/>
    </linearGradient>
  </defs>
  <rect width="360" height="220" fill="#FFFFFF"/>
  <circle cx="180" cy="110" r="88" fill="#F8FAFC" stroke="#E2E8F0" stroke-width="1.5"/>
  <circle cx="180" cy="110" r="62" fill="none" stroke="#C7D2FE" stroke-width="1.5" stroke-dasharray="6 6"/>
  <circle cx="180" cy="110" r="36" fill="#EEF2FF" stroke="#A5B4FC" stroke-width="1.5"/>
  <path d="M 180 110 L 254 58 A 90 90 0 0 1 268 124 Z" fill="url(#beamGrad)"/>
  <line x1="180" y1="110" x2="254" y2="58" stroke="#4F46E5" stroke-width="2.5" stroke-linecap="round"/>
  <circle cx="180" cy="110" r="16" fill="#4F46E5"/>
  <circle cx="180" cy="110" r="6" fill="#FFFFFF"/>
  <circle cx="244" cy="66" r="11" fill="#06B6D4"/>
  <circle cx="244" cy="66" r="4" fill="#FFFFFF"/>
  <circle cx="116" cy="76" r="9" fill="#10B981"/>
  <circle cx="116" cy="76" r="3.5" fill="#FFFFFF"/>
  <circle cx="226" cy="158" r="8" fill="#818CF8"/>
</svg>
"""
    transfer_svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 220" width="360" height="220">
  <defs>
    <linearGradient id="streamLine" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#4F46E5"/>
      <stop offset="50%" stop-color="#06B6D4"/>
      <stop offset="100%" stop-color="#10B981"/>
    </linearGradient>
  </defs>
  <rect width="360" height="220" fill="#FFFFFF"/>
  <rect x="34" y="64" width="76" height="92" rx="18" fill="#EEF2FF" stroke="#4F46E5" stroke-width="2.2"/>
  <rect x="52" y="88" width="40" height="8" rx="4" fill="#4F46E5"/>
  <rect x="52" y="104" width="28" height="8" rx="4" fill="#818CF8"/>
  <rect x="250" y="64" width="76" height="92" rx="18" fill="#ECFDF5" stroke="#059669" stroke-width="2.2"/>
  <polyline points="274,110 285,121 304,99" fill="none" stroke="#059669" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M 118 110 C 154 78, 206 142, 242 110" fill="none" stroke="url(#streamLine)" stroke-width="5" stroke-linecap="round"/>
  <path d="M 118 126 C 154 94, 206 158, 242 126" fill="none" stroke="#E0E7FF" stroke-width="2.5" stroke-dasharray="6 6"/>
  <circle cx="152" cy="99" r="7" fill="#4F46E5"/>
  <circle cx="182" cy="110" r="8" fill="#06B6D4"/>
  <circle cx="212" cy="120" r="7" fill="#10B981"/>
</svg>
"""
    history_svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 220" width="360" height="220">
  <rect width="360" height="220" fill="#FFFFFF"/>
  <rect x="66" y="34" width="228" height="44" rx="12" fill="#F8FAFC" stroke="#CBD5E1" stroke-width="1.8"/>
  <circle cx="92" cy="56" r="10" fill="#EEF2FF"/>
  <polyline points="89,59 95,53 95,59" fill="none" stroke="#4F46E5" stroke-width="2" stroke-linecap="round"/>
  <rect x="114" y="49" width="96" height="6" rx="3" fill="#334155"/>
  <rect x="114" y="61" width="60" height="5" rx="2.5" fill="#94A3B8"/>
  <rect x="242" y="49" width="34" height="14" rx="7" fill="#ECFDF5"/>
  <rect x="66" y="88" width="228" height="44" rx="12" fill="#FFFFFF" stroke="#4F46E5" stroke-width="2"/>
  <circle cx="92" cy="110" r="10" fill="#ECFEFF"/>
  <rect x="114" y="103" width="112" height="6" rx="3" fill="#0F172A"/>
  <rect x="114" y="115" width="74" height="5" rx="2.5" fill="#64748B"/>
  <rect x="242" y="103" width="34" height="14" rx="7" fill="#EEF2FF"/>
  <rect x="66" y="142" width="228" height="44" rx="12" fill="#F8FAFC" stroke="#E2E8F0" stroke-width="1.8"/>
  <circle cx="92" cy="164" r="10" fill="#ECFDF5"/>
  <rect x="114" y="157" width="84" height="6" rx="3" fill="#475569"/>
  <rect x="114" y="169" width="52" height="5" rx="2.5" fill="#94A3B8"/>
</svg>
"""
    vault_svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 220" width="360" height="220">
  <rect width="360" height="220" fill="#FFFFFF"/>
  <circle cx="180" cy="110" r="78" fill="#F8FAFC" stroke="#E2E8F0" stroke-width="1.8"/>
  <path d="M 180 46 L 232 68 L 232 108 C 232 142 209 164 180 176 C 151 164 128 142 128 108 L 128 68 Z" fill="#EEF2FF" stroke="#4F46E5" stroke-width="3" stroke-linejoin="round"/>
  <circle cx="180" cy="108" r="24" fill="#ECFDF5" stroke="#059669" stroke-width="2.4"/>
  <polyline points="170,108 177,116 192,100" fill="none" stroke="#059669" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="102" cy="84" r="10" fill="#ECFEFF" stroke="#0891B2" stroke-width="2"/>
  <circle cx="258" cy="136" r="10" fill="#ECFDF5" stroke="#10B981" stroke-width="2"/>
</svg>
"""
    write_text(ILLUST_DIR / "illust_radar_discovery.svg", radar_svg)
    write_text(ILLUST_DIR / "illust_transfer_stream.svg", transfer_svg)
    write_text(ILLUST_DIR / "illust_history_ledger.svg", history_svg)
    write_text(ILLUST_DIR / "illust_trusted_vault.svg", vault_svg)


def _kf(t: float, val: List[float], end: bool = False) -> Dict[str, Any]:
    if end:
        return {"t": t, "s": val}
    return {
        "t": t,
        "s": val,
        "i": {"x": [0.4], "y": [1.0]},
        "o": {"x": [0.2], "y": [0.0]},
    }


def _kf_scalar(t: float, val: float, end: bool = False) -> Dict[str, Any]:
    if end:
        return {"t": t, "s": [val]}
    return {
        "t": t,
        "s": [val],
        "i": {"x": [0.4], "y": [1.0]},
        "o": {"x": [0.2], "y": [0.0]},
    }


def _lottie_root(name: str, w: int, h: int, op: int, layers: List[Dict[str, Any]]) -> Dict[str, Any]:
    return {
        "v": "5.7.6",
        "fr": 60,
        "ip": 0,
        "op": op,
        "w": w,
        "h": h,
        "nm": name,
        "ddd": 0,
        "assets": [],
        "layers": layers,
    }


def _circle_ring_layer(
    ind: int,
    name: str,
    cx: float,
    cy: float,
    diameter: float,
    rgb: List[float],
    stroke_width: float,
    start_frame: int,
    end_frame: int,
    total_op: int,
) -> Dict[str, Any]:
    return {
        "ddd": 0,
        "ind": ind,
        "ty": 4,
        "nm": name,
        "sr": 1,
        "ks": {
            "o": {
                "a": 1,
                "k": [
                    _kf_scalar(start_frame, 0.0),
                    _kf_scalar(start_frame + 16, 85.0),
                    _kf_scalar(end_frame, 0.0, end=True),
                ],
            },
            "r": {"a": 0, "k": 0},
            "p": {"a": 0, "k": [cx, cy, 0]},
            "a": {"a": 0, "k": [0, 0, 0]},
            "s": {
                "a": 1,
                "k": [
                    {
                        "t": start_frame,
                        "s": [28.0, 28.0, 100.0],
                        "i": {"x": [0.2, 0.2, 0.2], "y": [1.0, 1.0, 1.0]},
                        "o": {"x": [0.1, 0.1, 0.1], "y": [0.0, 0.0, 0.0]},
                    },
                    {"t": end_frame, "s": [100.0, 100.0, 100.0]},
                ],
            },
        },
        "ao": 0,
        "shapes": [
            {
                "ty": "gr",
                "nm": "RingGroup",
                "it": [
                    {
                        "ty": "el",
                        "d": 1,
                        "s": {"a": 0, "k": [diameter, diameter]},
                        "p": {"a": 0, "k": [0, 0]},
                        "nm": "Ellipse",
                    },
                    {
                        "ty": "st",
                        "c": {"a": 0, "k": rgb + [1.0]},
                        "o": {"a": 0, "k": 100},
                        "w": {"a": 0, "k": stroke_width},
                        "lc": 2,
                        "lj": 2,
                        "nm": "Stroke",
                    },
                    {
                        "ty": "tr",
                        "p": {"a": 0, "k": [0, 0]},
                        "a": {"a": 0, "k": [0, 0]},
                        "s": {"a": 0, "k": [100, 100]},
                        "r": {"a": 0, "k": 0},
                        "o": {"a": 0, "k": 100},
                    },
                ],
            }
        ],
        "ip": 0,
        "op": total_op,
        "st": 0,
        "bm": 0,
    }


def _solid_dot_layer(
    ind: int,
    name: str,
    diameter: float,
    rgb: List[float],
    pos_kf: Any,
    scale_kf: Any,
    opacity_kf: Any,
    total_op: int,
) -> Dict[str, Any]:
    return {
        "ddd": 0,
        "ind": ind,
        "ty": 4,
        "nm": name,
        "sr": 1,
        "ks": {
            "o": opacity_kf,
            "r": {"a": 0, "k": 0},
            "p": pos_kf,
            "a": {"a": 0, "k": [0, 0, 0]},
            "s": scale_kf,
        },
        "ao": 0,
        "shapes": [
            {
                "ty": "gr",
                "nm": "DotGroup",
                "it": [
                    {
                        "ty": "el",
                        "d": 1,
                        "s": {"a": 0, "k": [diameter, diameter]},
                        "p": {"a": 0, "k": [0, 0]},
                        "nm": "Dot",
                    },
                    {
                        "ty": "fl",
                        "c": {"a": 0, "k": rgb + [1.0]},
                        "o": {"a": 0, "k": 100},
                        "r": 1,
                        "nm": "Fill",
                    },
                    {
                        "ty": "tr",
                        "p": {"a": 0, "k": [0, 0]},
                        "a": {"a": 0, "k": [0, 0]},
                        "s": {"a": 0, "k": [100, 100]},
                        "r": {"a": 0, "k": 0},
                        "o": {"a": 0, "k": 100},
                    },
                ],
            }
        ],
        "ip": 0,
        "op": total_op,
        "st": 0,
        "bm": 0,
    }


def generate_lottie_animations() -> None:
    indigo = [0.310, 0.275, 0.898]   # #4F46E5
    cyan = [0.024, 0.714, 0.831]     # #06B6D4
    emerald = [0.063, 0.725, 0.506]  # #10B981
    white = [1.0, 1.0, 1.0]

    # 1. radar_scan.json (200x200, 120 frames = 2.0s smooth loop)
    radar_layers = [
        _solid_dot_layer(
            1,
            "CoreInner",
            12,
            white,
            {"a": 0, "k": [100, 100, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            120,
        ),
        _solid_dot_layer(
            2,
            "CoreBeacon",
            34,
            indigo,
            {"a": 0, "k": [100, 100, 0]},
            {
                "a": 1,
                "k": [
                    {
                        "t": 0,
                        "s": [94, 94, 100],
                        "i": {"x": [0.4, 0.4, 0.4], "y": [1, 1, 1]},
                        "o": {"x": [0.2, 0.2, 0.2], "y": [0, 0, 0]},
                    },
                    {
                        "t": 60,
                        "s": [108, 108, 100],
                        "i": {"x": [0.4, 0.4, 0.4], "y": [1, 1, 1]},
                        "o": {"x": [0.2, 0.2, 0.2], "y": [0, 0, 0]},
                    },
                    {"t": 120, "s": [94, 94, 100]},
                ],
            },
            {"a": 0, "k": 100},
            120,
        ),
        _circle_ring_layer(3, "Wave1", 100, 100, 176, indigo, 3.0, 0, 100, 120),
        _circle_ring_layer(4, "Wave2", 100, 100, 176, cyan, 2.5, 40, 120, 120),
    ]
    radar_json = _lottie_root("near_share_radar_scan", 200, 200, 120, radar_layers)

    # 2. transfer_beam.json (240x80, 90 frames = 1.5s directional packet stream)
    def packet(ind: int, name: str, rgb: List[float], delay: int) -> Dict[str, Any]:
        t0 = delay
        t1 = delay + 54
        return _solid_dot_layer(
            ind,
            name,
            14,
            rgb,
            {
                "a": 1,
                "k": [
                    {
                        "t": t0,
                        "s": [36, 40, 0],
                        "i": {"x": 0.35, "y": 1.0},
                        "o": {"x": 0.2, "y": 0.0},
                    },
                    {"t": t1, "s": [204, 40, 0]},
                ],
            },
            {"a": 0, "k": [100, 100, 100]},
            {
                "a": 1,
                "k": [
                    _kf_scalar(t0, 0.0),
                    _kf_scalar(t0 + 10, 100.0),
                    _kf_scalar(t1 - 10, 100.0),
                    _kf_scalar(t1, 0.0, end=True),
                ],
            },
            90,
        )

    transfer_layers = [
        _solid_dot_layer(
            1,
            "SourceNode",
            22,
            indigo,
            {"a": 0, "k": [28, 40, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            90,
        ),
        _solid_dot_layer(
            2,
            "DestNode",
            22,
            emerald,
            {"a": 0, "k": [212, 40, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            90,
        ),
        packet(3, "Packet1", indigo, 0),
        packet(4, "Packet2", cyan, 18),
        packet(5, "Packet3", emerald, 36),
    ]
    transfer_json = _lottie_root("near_share_transfer_beam", 240, 80, 90, transfer_layers)

    # 3. sas_shield_lock.json (160x160, 100 frames)
    shield_layers = [
        _solid_dot_layer(
            1,
            "CenterLockDot",
            14,
            white,
            {"a": 0, "k": [80, 80, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            100,
        ),
        _solid_dot_layer(
            2,
            "ShieldCore",
            52,
            emerald,
            {"a": 0, "k": [80, 80, 0]},
            {
                "a": 1,
                "k": [
                    {
                        "t": 0,
                        "s": [88, 88, 100],
                        "i": {"x": [0.3, 0.3, 0.3], "y": [1, 1, 1]},
                        "o": {"x": [0.2, 0.2, 0.2], "y": [0, 0, 0]},
                    },
                    {
                        "t": 50,
                        "s": [104, 104, 100],
                        "i": {"x": [0.3, 0.3, 0.3], "y": [1, 1, 1]},
                        "o": {"x": [0.2, 0.2, 0.2], "y": [0, 0, 0]},
                    },
                    {"t": 100, "s": [88, 88, 100]},
                ],
            },
            {"a": 0, "k": 100},
            100,
        ),
        _circle_ring_layer(3, "TrustHalo1", 80, 80, 136, emerald, 3.0, 0, 90, 100),
        _circle_ring_layer(4, "TrustHalo2", 80, 80, 136, indigo, 2.2, 30, 100, 100),
    ]
    shield_json = _lottie_root("near_share_sas_shield", 160, 160, 100, shield_layers)

    # 4. hotspot_beacon.json (160x160, 110 frames)
    hotspot_layers = [
        _solid_dot_layer(
            1,
            "BeaconPin",
            10,
            white,
            {"a": 0, "k": [80, 80, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            110,
        ),
        _solid_dot_layer(
            2,
            "BeaconHub",
            32,
            cyan,
            {"a": 0, "k": [80, 80, 0]},
            {"a": 0, "k": [100, 100, 100]},
            {"a": 0, "k": 100},
            110,
        ),
        _circle_ring_layer(3, "MeshWaveA", 80, 80, 140, cyan, 3.0, 0, 85, 110),
        _circle_ring_layer(4, "MeshWaveB", 80, 80, 140, indigo, 2.5, 28, 110, 110),
    ]
    hotspot_json = _lottie_root("near_share_hotspot_beacon", 160, 160, 110, hotspot_layers)

    ANIM_DIR.mkdir(parents=True, exist_ok=True)
    (ANIM_DIR / "radar_scan.json").write_text(json.dumps(radar_json), encoding="utf-8")
    (ANIM_DIR / "transfer_beam.json").write_text(json.dumps(transfer_json), encoding="utf-8")
    (ANIM_DIR / "sas_shield_lock.json").write_text(json.dumps(shield_json), encoding="utf-8")
    (ANIM_DIR / "hotspot_beacon.json").write_text(json.dumps(hotspot_json), encoding="utf-8")


def main() -> None:
    generate_brand_svgs()
    generate_duotone_icons()
    generate_illustrations()
    generate_lottie_animations()
    print("Generated brand SVGs, 18 duotone SVG icons, 4 spot illustrations, and 4 Lottie JSON animations.")


if __name__ == "__main__":
    main()

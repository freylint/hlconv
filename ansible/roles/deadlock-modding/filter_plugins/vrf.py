"""Ansible filter plugin for Source 2 VRF binary resource operations."""

import base64
import struct
import xml.etree.ElementTree as ET
import zlib

from ansible.errors import AnsibleFilterError

DEFAULT_VSVG_REDI = bytes.fromhex(
    "000000000000000000000000000000000000000000000000"
    "380000000100000000000000000000000000000000000000"
    "000000000000000000000000000000000000000000000000"
    "000000000000000010000000230000000200000000000000"
    "566563746f7220477261706869632056657273696f6e00"
    "436f6d70696c65566563746f724772617068696300"
)


def _b64_decode(val: str, name: str) -> bytes:
    try:
        return base64.b64decode(val)
    except Exception as exc:
        raise AnsibleFilterError(f"{name}: invalid base64 input: {exc}") from exc


def _b64_encode(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def vrf_default_vsvg_redi(_=None) -> str:
    return _b64_encode(DEFAULT_VSVG_REDI)


def vrf_parse_blocks(b64_data: str) -> dict:
    data = _b64_decode(b64_data, "vrf_parse_blocks")
    if len(data) < 16:
        raise AnsibleFilterError("vrf_parse_blocks: input shorter than 16-byte VRF header")
    _, hdr_ver, ver, block_off, block_cnt = struct.unpack_from("<IHHII", data, 0)
    pos = 8 + block_off
    blocks = {}
    for _ in range(block_cnt):
        if pos + 12 > len(data):
            raise AnsibleFilterError("vrf_parse_blocks: truncated VRF block table")
        btype = data[pos:pos + 4].decode("ascii", "replace")
        boff, bsize = struct.unpack_from("<II", data, pos + 4)
        abs_off = pos + 4 + boff
        if abs_off + bsize > len(data):
            raise AnsibleFilterError(f"vrf_parse_blocks: block {btype} extends past EOF")
        blocks[btype] = _b64_encode(data[abs_off:abs_off + bsize])
        pos += 12
    return {"hdr_ver": hdr_ver, "ver": ver, "blocks": blocks}


def vrf_data_block(b64_payload: str) -> str:
    payload = _b64_decode(b64_payload, "vrf_data_block")
    return _b64_encode(struct.pack("<IH", zlib.crc32(payload) & 0xFFFFFFFF, 0) + payload)


def vrf_build_resource(block_list: list, hdr_ver: int = 12, ver: int = 3) -> str:
    decoded = []
    for item in block_list:
        if not isinstance(item, (list, tuple)) or len(item) != 2:
            raise AnsibleFilterError("vrf_build_resource: each block must be [type, b64_data]")
        btype, b64_bdata = item
        decoded.append((str(btype), _b64_decode(b64_bdata, f"vrf_build_resource({btype})")))

    n = len(decoded)
    table_end = 16 + n * 12
    cur = (table_end + 15) & ~15
    body = bytearray(cur)
    entries = []
    for i, (btype, bdata) in enumerate(decoded):
        entry_pos = 16 + i * 12
        rel_off = cur - (entry_pos + 4)
        entries.append((btype.encode("ascii"), rel_off, len(bdata)))
        body.extend(bdata)
        cur += len(bdata)
        if i + 1 < n:
            pad_len = (-cur) & 15
            body.extend(b"\x00" * pad_len)
            cur += pad_len
    struct.pack_into("<IHHII", body, 0, len(body), int(hdr_ver), int(ver), 8, n)
    for i, (bt, ro, sz) in enumerate(entries):
        struct.pack_into("<4sII", body, 16 + i * 12, bt, ro, sz)
    return _b64_encode(bytes(body))


def _lz4_decompress(src: bytes, out_len: int) -> bytes:
    out = bytearray()
    i = 0
    n = len(src)
    while i < n:
        token = src[i]
        i += 1
        lit_len = token >> 4
        if lit_len == 15:
            while True:
                b = src[i]
                i += 1
                lit_len += b
                if b != 255:
                    break
        out.extend(src[i:i + lit_len])
        i += lit_len
        if i >= n:
            break
        offset = struct.unpack_from("<H", src, i)[0]
        i += 2
        match_len = (token & 0x0F) + 4
        if (token & 0x0F) == 15:
            while True:
                b = src[i]
                i += 1
                match_len += b
                if b != 255:
                    break
        start = len(out) - offset
        for k in range(match_len):
            out.append(out[start + k])
    if len(out) != out_len:
        raise AnsibleFilterError(f"LZ4 size {len(out)} != {out_len}")
    return bytes(out)


def vrf_patch_laco_xml(b64_laco: str, stock_xml: str, edited_xml: str, label: str = "") -> str:
    prefix = f"panorama/{label} " if label else ""
    try:
        stock_root = ET.fromstring(stock_xml)
        edited_root = ET.fromstring(edited_xml)
    except ET.ParseError as exc:
        raise AnsibleFilterError(f"{prefix}(XML parse error: {exc})") from exc

    # Only attribute value edits can be patched in LaCo without resourcecompiler.exe.
    changes = []
    stack = [(stock_root, edited_root)]
    while stack:
        sa, sb = stack.pop()
        if sa.tag != sb.tag or set(sa.attrib.keys()) != set(sb.attrib.keys()):
            raise AnsibleFilterError(f"{prefix}(structural XML changes need resourcecompiler.exe)")
        ca, cb = list(sa), list(sb)
        if len(ca) != len(cb):
            raise AnsibleFilterError(f"{prefix}(structural XML changes need resourcecompiler.exe)")
        for k in sa.attrib:
            if sa.attrib[k] != sb.attrib[k]:
                pair = (sa.attrib[k], sb.attrib[k])
                if pair not in changes:
                    changes.append(pair)
        stack.extend(zip(ca, cb))

    laco = _b64_decode(b64_laco, "vrf_patch_laco_xml")
    if len(laco) < 120 or laco[:4] != b"\x053VK":
        raise AnsibleFilterError(f"{prefix}(unsupported LaCo KV3 header)")

    comp_method = struct.unpack_from("<I", laco, 20)[0]
    cnt1 = struct.unpack_from("<I", laco, 28)[0]
    buf0_uncomp, buf0_comp, buf1_uncomp, buf1_comp = struct.unpack_from("<IIII", laco, 72)
    hdr = bytearray(laco[:120])
    if comp_method == 1:
        b0 = _lz4_decompress(laco[120:120 + buf0_comp], buf0_uncomp)
        b1 = _lz4_decompress(laco[120 + buf0_comp:120 + buf0_comp + buf1_comp], buf1_uncomp)
    elif comp_method == 0:
        b0 = laco[120:120 + buf0_comp]
        b1 = laco[120 + buf0_comp:120 + buf0_comp + buf1_comp]
    else:
        raise AnsibleFilterError(f"{prefix}(unsupported KV3 compression {comp_method})")

    orig_pad = (-cnt1) % 4
    str_sec = b0[:cnt1]
    rest_b0 = b0[cnt1 + orig_pad:]

    for old_val, new_val in changes:
        old_bytes = old_val.encode("utf-8") + b"\x00"
        new_bytes = new_val.encode("utf-8") + b"\x00"
        if str_sec.count(old_bytes) != 1:
            raise AnsibleFilterError(f"{prefix}(ambiguous XML value edit needs resourcecompiler.exe)")
        str_sec = str_sec.replace(old_bytes, new_bytes, 1)

    new_cnt1 = len(str_sec)
    new_pad = (-new_cnt1) % 4
    new_b0 = str_sec + (b"\x00" * new_pad) + rest_b0
    struct.pack_into("<IHH", hdr, 20, 0, 0, 0)
    struct.pack_into("<I", hdr, 28, new_cnt1)
    struct.pack_into("<II", hdr, 48, len(new_b0) + len(b1), len(new_b0) + len(b1))
    struct.pack_into("<IIII", hdr, 72, len(new_b0), len(new_b0), len(b1), len(b1))
    return _b64_encode(bytes(hdr) + new_b0 + b1)


def _xml_trees_equal(a: ET.Element, b: ET.Element) -> bool:
    if a.tag != b.tag or a.attrib != b.attrib:
        return False
    ca, cb = list(a), list(b)
    if len(ca) != len(cb):
        return False
    return all(_xml_trees_equal(xa, xb) for xa, xb in zip(ca, cb))


def vrf_xml_trees_equal(xml_a: str, xml_b: str) -> bool:
    try:
        return _xml_trees_equal(ET.fromstring(xml_a), ET.fromstring(xml_b))
    except ET.ParseError as exc:
        raise AnsibleFilterError(f"vrf_xml_trees_equal: XML parse error: {exc}") from exc


class FilterModule:
    def filters(self):
        return {
            "vrf_default_vsvg_redi": vrf_default_vsvg_redi,
            "vrf_parse_blocks": vrf_parse_blocks,
            "vrf_data_block": vrf_data_block,
            "vrf_build_resource": vrf_build_resource,
            "vrf_patch_laco_xml": vrf_patch_laco_xml,
            "vrf_xml_trees_equal": vrf_xml_trees_equal,
        }

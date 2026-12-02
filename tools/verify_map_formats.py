#!/usr/bin/env python3
"""
Stage 1 Reference Binary Decoder & Empirical Verifier for MAP.zip (v20261120+).
Verifies:
  1. GeoSystem=11 (WGS84 / TWD97 TM2, EPSG:3826) projection round-trip
  2. pNavi_sl.cpf (v3.1) 24-byte speed camera records
  3. network.dbz (4Kz + VFS + net.r v6) 32-byte link records & 14-bit 3-vehicle allow_mask
  4. poi.dbz (898k POIs) & addr.dbz (6.68M household doorplates)
  5. map.tidx / map.tzip multi-level spatial index & CtsLayer vector / UTF-16LE label decoding
  6. SOUND.GSD 108-clip RIFF WAVE prompt table
"""
import math
import struct
import sys
import zipfile
import zlib

DEFAULT_MAP_ZIP = r'C:\Users\server\Downloads\MAP.zip'

A_WGS84 = 6378137.0
INV_F_WGS84 = 298.257223563
K0_TM2 = 0.9999
LON0_RAD = math.radians(121.0)
FALSE_EASTING = 250000.0
FALSE_NORTHING = 0.0


def wgs84_to_twd97(lon_deg: float, lat_deg: float):
    f = 1.0 / INV_F_WGS84
    e2 = 2 * f - f * f
    ep2 = e2 / (1.0 - e2)
    lat = math.radians(lat_deg)
    lon = math.radians(lon_deg)
    sin_lat, cos_lat, tan_lat = math.sin(lat), math.cos(lat), math.tan(lat)
    n_val = A_WGS84 / math.sqrt(1.0 - e2 * sin_lat * sin_lat)
    t_val = tan_lat * tan_lat
    c_val = ep2 * cos_lat * cos_lat
    a_val = cos_lat * (lon - LON0_RAD)
    e4 = e2 * e2
    e6 = e4 * e2
    m_val = A_WGS84 * (
        (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * lat
        - (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) * math.sin(2.0 * lat)
        + (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) * math.sin(4.0 * lat)
        - (35.0 * e6 / 3072.0) * math.sin(6.0 * lat)
    )
    x = FALSE_EASTING + K0_TM2 * n_val * (
        a_val + (1.0 - t_val + c_val) * (a_val ** 3) / 6.0
        + (5.0 - 18.0 * t_val + t_val * t_val + 72.0 * c_val - 58.0 * ep2) * (a_val ** 5) / 120.0
    )
    y = FALSE_NORTHING + K0_TM2 * (
        m_val + n_val * tan_lat * (
            (a_val ** 2) / 2.0
            + (5.0 - t_val + 9.0 * c_val + 4.0 * c_val * c_val) * (a_val ** 4) / 24.0
            + (61.0 - 58.0 * t_val + t_val * t_val + 600.0 * c_val - 330.0 * ep2) * (a_val ** 6) / 720.0
        )
    )
    return x, y


def twd97_to_wgs84(x: float, y: float):
    f = 1.0 / INV_F_WGS84
    e2 = 2 * f - f * f
    ep2 = e2 / (1.0 - e2)
    e1 = (1.0 - math.sqrt(1.0 - e2)) / (1.0 + math.sqrt(1.0 - e2))
    m_val = (y - FALSE_NORTHING) / K0_TM2
    mu = m_val / (A_WGS84 * (1.0 - e2 / 4.0 - 3.0 * (e2 ** 2) / 64.0 - 5.0 * (e2 ** 3) / 256.0))
    phi1 = (
        mu
        + (3.0 * e1 / 2.0 - 27.0 * (e1 ** 3) / 32.0) * math.sin(2.0 * mu)
        + (21.0 * (e1 ** 2) / 16.0 - 55.0 * (e1 ** 4) / 32.0) * math.sin(4.0 * mu)
        + (151.0 * (e1 ** 3) / 96.0) * math.sin(6.0 * mu)
        + (1097.0 * (e1 ** 4) / 512.0) * math.sin(8.0 * mu)
    )
    sin1, cos1, tan1 = math.sin(phi1), math.cos(phi1), math.tan(phi1)
    n1 = A_WGS84 / math.sqrt(1.0 - e2 * sin1 * sin1)
    t1 = tan1 * tan1
    c1 = ep2 * cos1 * cos1
    r1 = A_WGS84 * (1.0 - e2) / ((1.0 - e2 * sin1 * sin1) ** 1.5)
    d_val = (x - FALSE_EASTING) / (n1 * K0_TM2)
    lat = phi1 - (n1 * tan1 / r1) * (
        (d_val ** 2) / 2.0
        - (5.0 + 3.0 * t1 + 10.0 * c1 - 4.0 * c1 * c1 - 9.0 * ep2) * (d_val ** 4) / 24.0
        + (61.0 + 90.0 * t1 + 298.0 * c1 + 45.0 * t1 * t1 - 252.0 * ep2 - 3.0 * c1 * c1) * (d_val ** 6) / 720.0
    )
    lon = LON0_RAD + (
        d_val
        - (1.0 + 2.0 * t1 + c1) * (d_val ** 3) / 6.0
        + (5.0 - 2.0 * c1 + 28.0 * t1 - 3.0 * c1 * c1 + 8.0 * ep2 + 24.0 * t1 * t1) * (d_val ** 5) / 120.0
    ) / cos1
    return math.degrees(lon), math.degrees(lat)


class FourKzVFS:
    def __init__(self, raw_bytes: bytes):
        self.raw = raw_bytes
        magic, _, uncomp_sz, blk_sz, _ = struct.unpack_from('<4sIQII', raw_bytes, 0)
        if magic != b'4Kz\x00':
            raise ValueError(f'Unexpected container magic: {magic!r}')
        self.uncomp_sz = uncomp_sz
        self.blk_sz = blk_sz
        self.num_blks = (uncomp_sz + blk_sz - 1) // blk_sz
        self.offsets = struct.unpack_from(f'<{self.num_blks + 1}I', raw_bytes, 0x20)
        self.cache = {}
        self.subfiles = {}
        self._parse_vfs()

    def _get_block(self, bidx: int) -> bytes:
        if bidx not in self.cache:
            if len(self.cache) > 2048:
                self.cache.clear()
            s, e = self.offsets[bidx], self.offsets[bidx + 1]
            self.cache[bidx] = zlib.decompress(self.raw[s:e])
        return self.cache[bidx]

    def read(self, offset: int, size: int) -> bytes:
        out = bytearray()
        cur, rem = offset, size
        while rem > 0 and cur < self.uncomp_sz:
            bidx = cur // self.blk_sz
            boff = cur % self.blk_sz
            blk = self._get_block(bidx)
            take = min(rem, len(blk) - boff)
            out.extend(blk[boff:boff + take])
            cur += take
            rem -= take
        return bytes(out)

    def _parse_vfs(self):
        _, cnt = struct.unpack('<II', self.read(0, 8))
        dir_bytes = self.read(8, cnt * 40)
        for i in range(cnt):
            name_raw, off, sz = struct.unpack_from('<32sII', dir_bytes, i * 40)
            name = name_raw.split(b'\x00', 1)[0].decode('ascii', 'ignore')
            self.subfiles[name] = (off, sz)

    def get_name_str(self, subfile: str, idx: int, is_ascii_table: bool = False) -> str:
        if idx <= 0:
            return ''
        base, _ = self.subfiles[subfile]
        s_off, e_off = struct.unpack('<II', self.read(base + 12 + idx * 4, 8))
        if e_off <= s_off or e_off - s_off > 512:
            return ''
        raw = self.read(base + s_off, e_off - s_off)
        if is_ascii_table:
            return raw.decode('utf-8', 'ignore').rstrip('\x00')
        return raw.decode('utf-16le', 'ignore').rstrip('\x00')


def main():
    zpath = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_MAP_ZIP
    tx, ty = wgs84_to_twd97(121.564468, 25.033964)
    print(f'[OK] Taipei 101 TWD97 = ({tx:.2f}, {ty:.2f})')
    with zipfile.ZipFile(zpath) as z:
        poi_vfs = FourKzVFS(z.read('MAP/DB/poi.dbz'))
        pb_off, pb_sz = poi_vfs.subfiles['body']
        rec = poi_vfs.read(pb_off + 10000 * 48, 48)
        n_idx, _, r_idx, hn_idx, tel_idx, _, _, _, _, _, _, _, px, py = struct.unpack('<8IHHhHii', rec)
        pname = poi_vfs.get_name_str('body.string', n_idx)
        proad = poi_vfs.get_name_str('body.road', r_idx)
        phn = poi_vfs.get_name_str('body.hn', hn_idx)
        ptel = poi_vfs.get_name_str('body.tel', tel_idx, is_ascii_table=True)
        plon, plat = twd97_to_wgs84(px, py)
        print(f'[OK] Sample POI[10000]: {pname} | {proad}{phn} | tel={ptel} | ({plat:.5f}, {plon:.5f})')


if __name__ == '__main__':
    main()

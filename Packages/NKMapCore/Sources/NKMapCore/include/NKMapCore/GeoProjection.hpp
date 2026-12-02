#pragma once
#include <cstdint>

namespace nkmap {

struct Wgs84Coord {
    double lon = 0.0; // Degrees East
    double lat = 0.0; // Degrees North
};

struct Twd97Coord {
    double x = 0.0; // Easting in meters (EPSG:3826, GeoSystem=11)
    double y = 0.0; // Northing in meters
};

struct Twd97Box {
    double min_x = 0.0;
    double min_y = 0.0;
    double max_x = 0.0;
    double max_y = 0.0;
};

class GeoProjection {
public:
    // Exact WGS84 / TWD97 TM2 (GeoEllips=2, GeoSystem=11) forward & inverse projection
    static Twd97Coord wgs84ToTwd97(double lon_deg, double lat_deg) noexcept;
    static Wgs84Coord twd97ToWgs84(double x_m, double y_m) noexcept;

    // Web Mercator Slippy Tile (z/x/y) <-> WGS84 & TWD97 bounding box
    static Wgs84Coord tileCornerToWgs84(int z, int tile_x, int tile_y) noexcept;
    static Twd97Box webMercatorTileToTwd97Box(int z, int tile_x, int tile_y) noexcept;

    // Normalize WGS84 -> Web Mercator tile local [0, extent] integer coordinates (MVT v2.1)
    static void wgs84ToTileLocal(double lon_deg, double lat_deg, int z, int tile_x, int tile_y,
                                 uint32_t extent, int32_t& out_px, int32_t& out_py) noexcept;

    // Euclidean planar distance in meters (accurate within <0.02% across Taiwan TWD97)
    static double planarDistance(double x1, double y1, double x2, double y2) noexcept;

    // Bearing in degrees [0, 360) clockwise from true north
    static double planarBearingDeg(double x1, double y1, double x2, double y2) noexcept;
};

} // namespace nkmap

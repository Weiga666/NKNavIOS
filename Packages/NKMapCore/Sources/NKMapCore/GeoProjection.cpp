#include "NKMapCore/GeoProjection.hpp"
#include <algorithm>
#include <cmath>

namespace nkmap {

namespace {
constexpr double kPi = 3.1415926535897932384626433832795;
constexpr double kDegToRad = kPi / 180.0;
constexpr double kRadToDeg = 180.0 / kPi;

// Extracted from CGeoCoordConv (GeoEllips = 2, GeoSystem = 11)
constexpr double kMajorAxis = 6378137.0;
constexpr double kInvFlattening = 298.257223563;
constexpr double kScaleFactor = 0.9999;
constexpr double kLonCenterRad = 121.0 * kDegToRad;
constexpr double kFalseEasting = 250000.0;
constexpr double kFalseNorthing = 0.0;
} // namespace

Twd97Coord GeoProjection::wgs84ToTwd97(double lon_deg, double lat_deg) noexcept {
    constexpr double f = 1.0 / kInvFlattening;
    constexpr double e2 = 2.0 * f - f * f;
    constexpr double ep2 = e2 / (1.0 - e2);
    constexpr double e4 = e2 * e2;
    constexpr double e6 = e4 * e2;

    const double lat = lat_deg * kDegToRad;
    const double lon = lon_deg * kDegToRad;
    const double sin_lat = std::sin(lat);
    const double cos_lat = std::cos(lat);
    const double tan_lat = std::tan(lat);

    const double N = kMajorAxis / std::sqrt(1.0 - e2 * sin_lat * sin_lat);
    const double T = tan_lat * tan_lat;
    const double C = ep2 * cos_lat * cos_lat;
    const double A = cos_lat * (lon - kLonCenterRad);
    const double A2 = A * A;
    const double A3 = A2 * A;
    const double A4 = A2 * A2;
    const double A5 = A4 * A;
    const double A6 = A4 * A2;

    const double M = kMajorAxis * (
        (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * lat
        - (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) * std::sin(2.0 * lat)
        + (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) * std::sin(4.0 * lat)
        - (35.0 * e6 / 3072.0) * std::sin(6.0 * lat)
    );

    const double x = kFalseEasting + kScaleFactor * N * (
        A + (1.0 - T + C) * A3 / 6.0
        + (5.0 - 18.0 * T + T * T + 72.0 * C - 58.0 * ep2) * A5 / 120.0
    );
    const double y = kFalseNorthing + kScaleFactor * (
        M + N * tan_lat * (
            A2 / 2.0
            + (5.0 - T + 9.0 * C + 4.0 * C * C) * A4 / 24.0
            + (61.0 - 58.0 * T + T * T + 600.0 * C - 330.0 * ep2) * A6 / 720.0
        )
    );
    return {x, y};
}

Wgs84Coord GeoProjection::twd97ToWgs84(double x_m, double y_m) noexcept {
    constexpr double f = 1.0 / kInvFlattening;
    constexpr double e2 = 2.0 * f - f * f;
    constexpr double ep2 = e2 / (1.0 - e2);
    constexpr double e4 = e2 * e2;
    constexpr double e6 = e4 * e2;
    const double sqrt_1_e2 = std::sqrt(1.0 - e2);
    const double e1 = (1.0 - sqrt_1_e2) / (1.0 + sqrt_1_e2);
    const double e1_2 = e1 * e1;
    const double e1_3 = e1_2 * e1;
    const double e1_4 = e1_2 * e1_2;

    const double M = (y_m - kFalseNorthing) / kScaleFactor;
    const double mu = M / (kMajorAxis * (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0));
    const double phi1 = mu
        + (3.0 * e1 / 2.0 - 27.0 * e1_3 / 32.0) * std::sin(2.0 * mu)
        + (21.0 * e1_2 / 16.0 - 55.0 * e1_4 / 32.0) * std::sin(4.0 * mu)
        + (151.0 * e1_3 / 96.0) * std::sin(6.0 * mu)
        + (1097.0 * e1_4 / 512.0) * std::sin(8.0 * mu);

    const double sin1 = std::sin(phi1);
    const double cos1 = std::cos(phi1);
    const double tan1 = std::tan(phi1);
    const double one_minus = 1.0 - e2 * sin1 * sin1;
    const double N1 = kMajorAxis / std::sqrt(one_minus);
    const double T1 = tan1 * tan1;
    const double C1 = ep2 * cos1 * cos1;
    const double R1 = kMajorAxis * (1.0 - e2) / (one_minus * std::sqrt(one_minus));

    const double D = (x_m - kFalseEasting) / (N1 * kScaleFactor);
    const double D2 = D * D;
    const double D3 = D2 * D;
    const double D4 = D2 * D2;
    const double D5 = D4 * D;
    const double D6 = D4 * D2;

    const double lat_rad = phi1 - (N1 * tan1 / R1) * (
        D2 / 2.0
        - (5.0 + 3.0 * T1 + 10.0 * C1 - 4.0 * C1 * C1 - 9.0 * ep2) * D4 / 24.0
        + (61.0 + 90.0 * T1 + 298.0 * C1 + 45.0 * T1 * T1 - 252.0 * ep2 - 3.0 * C1 * C1) * D6 / 720.0
    );
    const double lon_rad = kLonCenterRad + (
        D
        - (1.0 + 2.0 * T1 + C1) * D3 / 6.0
        + (5.0 - 2.0 * C1 + 28.0 * T1 - 3.0 * C1 * C1 + 8.0 * ep2 + 24.0 * T1 * T1) * D5 / 120.0
    ) / cos1;

    return {lon_rad * kRadToDeg, lat_rad * kRadToDeg};
}

Wgs84Coord GeoProjection::tileCornerToWgs84(int z, int tile_x, int tile_y) noexcept {
    const double n = std::ldexp(1.0, z);
    const double lon_deg = (static_cast<double>(tile_x) / n) * 360.0 - 180.0;
    const double lat_rad = std::atan(std::sinh(kPi * (1.0 - 2.0 * static_cast<double>(tile_y) / n)));
    return {lon_deg, lat_rad * kRadToDeg};
}

Twd97Box GeoProjection::webMercatorTileToTwd97Box(int z, int tile_x, int tile_y) noexcept {
    const auto nw = tileCornerToWgs84(z, tile_x, tile_y);
    const auto se = tileCornerToWgs84(z, tile_x + 1, tile_y + 1);
    const auto p00 = wgs84ToTwd97(nw.lon, nw.lat);
    const auto p10 = wgs84ToTwd97(se.lon, nw.lat);
    const auto p01 = wgs84ToTwd97(nw.lon, se.lat);
    const auto p11 = wgs84ToTwd97(se.lon, se.lat);
    return {
        std::min({p00.x, p10.x, p01.x, p11.x}),
        std::min({p00.y, p10.y, p01.y, p11.y}),
        std::max({p00.x, p10.x, p01.x, p11.x}),
        std::max({p00.y, p10.y, p01.y, p11.y})
    };
}

void GeoProjection::wgs84ToTileLocal(double lon_deg, double lat_deg, int z, int tile_x, int tile_y,
                                     uint32_t extent, int32_t& out_px, int32_t& out_py) noexcept {
    const double n = std::ldexp(1.0, z);
    const double x_global = ((lon_deg + 180.0) / 360.0) * n;
    const double lat_rad = lat_deg * kDegToRad;
    const double y_global = (1.0 - std::log(std::tan(lat_rad) + 1.0 / std::cos(lat_rad)) / kPi) * 0.5 * n;
    out_px = static_cast<int32_t>(std::llround((x_global - static_cast<double>(tile_x)) * static_cast<double>(extent)));
    out_py = static_cast<int32_t>(std::llround((y_global - static_cast<double>(tile_y)) * static_cast<double>(extent)));
}

double GeoProjection::planarDistance(double x1, double y1, double x2, double y2) noexcept {
    return std::hypot(x2 - x1, y2 - y1);
}

double GeoProjection::planarBearingDeg(double x1, double y1, double x2, double y2) noexcept {
    double deg = std::atan2(x2 - x1, y2 - y1) * kRadToDeg;
    if (deg < 0.0) {
        deg += 360.0;
    }
    return deg;
}

} // namespace nkmap

// The coverage map's cells: 0.002° of latitude by 0.0025° of longitude (about 220 by 210 m in Ohio), as the website counts them.

const double cellLatDeg = 0.002;
const double cellLonDeg = 0.0025;

(int, int) cellIndexOf(double lat, double lon) => ((lat / cellLatDeg).floor(), (lon / cellLonDeg).floor());

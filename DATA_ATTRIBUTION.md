# Data attribution

## OTP “Namtang” public-transport data

The bundled file `assets/bangkok_bus_network.json` is a transformed subset of the Office of Transport and Traffic Policy and Planning (OTP/สนข.) “Namtang” open public-transport data.

- Original publisher: Office of Transport and Traffic Policy and Planning (OTP), Ministry of Transport, Thailand
- Official open-data page: <https://namtang-api.otp.go.th/opendata>
- Licence: [Creative Commons Attribution 4.0 International (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/)
- Snapshot used: GTFS feed version `20230422`
- Snapshot mirror: <https://github.com/asiripanich/bangkok-gtfs/tree/fa103ca24d78fe628469c4ead31f9dcd8e5f3319/data/gtfs>

### Transformations made by Rot Duam

`tool/build_bus_network.py`:

1. keeps BMTA routes with GTFS `route_type == 3`;
2. selects one longest representative trip for each route/direction variant;
3. removes repeated occurrences of the same stop within that representative pattern, preventing ambiguous loop states in the compact mobile graph;
4. estimates missing or implausible segment times from stop-to-stop distance;
5. emits compact JSON containing stops, route labels, estimated fares, waits, and segment minutes.

The transformed asset is static planning data, not a live timetable. OTP and the upstream agencies do not endorse Rot Duam. Changes made by this project may introduce differences from the original feed.

## OpenStreetMap

Map tiles and geocoding results use OpenStreetMap data. Copyright and licence information: <https://www.openstreetmap.org/copyright>.

## OSRM

Road-route calculations use the public OSRM demonstration service in prototype builds: <https://project-osrm.org/>. OSRM-derived results are estimates and the public demonstration service has no production SLA.

# รถด่วน · Rot Duam

![หน้าจอแอปรถด่วนบนมือถือ](docs/app-preview.png)

แอป Flutter สำหรับวางแผนการเดินทางแบบ **door-to-door ในกรุงเทพฯ** ผู้ใช้ค้นหาสถานที่หรือปักหมุดบนแผนที่ แล้วเปรียบเทียบเส้นทางเดิน รถเมล์ BTS, MRT, SRT แท็กซี่ และบริการเรียกรถ

## ความสามารถ

- ค้นหาสถานที่ภาษาไทย/อังกฤษในเขตกรุงเทพฯ ด้วย OpenStreetMap Nominatim
- แตะแผนที่ค้างไว้เพื่อกำหนดต้นทางหรือปลายทางได้ทุกพิกัด
- คำนวณ first/last mile เป็นการเดิน รถเมล์ หรือแท็กซี่
- คำนวณเส้นทางรถไฟ BTS, MRT และ SRT ด้วย graph routing
- เส้นทางรถเมล์ BMTA แบบออฟไลน์ 3,872 ป้าย และ 312 route variants
- เปรียบเทียบทางเลือกขนส่งสาธารณะ รถเมล์ เดิน และแท็กซี่
- คำนวณค่าโดยสารรถไฟ รถเมล์ และแท็กซี่โดยประมาณ
- ใช้ OSRM แสดงแนวถนนและระยะทางสำหรับเส้นทางรถยนต์
- เปิดหน้าทางการของ Grab, Bolt หรือ LINE MAN พร้อมคัดลอกพิกัดของ **ช่วงแท็กซี่ที่เลือก**
- แสดงแต่ละช่วงการเดินทางด้วยสีและไอคอนบนแผนที่
- อินเทอร์เฟซ map-first แบบ Material พร้อม bottom tab bar แยกเส้นทาง รายการบันทึก ประวัติ และศูนย์ความเป็นส่วนตัว
- route bottom sheet ลากลงเพื่อย่อเป็นแถบสรุป และลากขึ้นเพื่อเปิดรายละเอียดได้
- บันทึกเส้นทางโปรดและประวัติในอุปกรณ์แบบ opt-in พร้อม retention, export และ delete controls
- Firebase Analytics แบบ opt-in แยกวัตถุประสงค์ ปิดเป็นค่าเริ่มต้น และไม่ส่งข้อความค้นหาหรือพิกัดใน custom events

ลำดับชั้นข้อมูลและ interaction ใช้รูปแบบที่คุ้นเคยจาก Google Maps เป็นแรงบันดาลใจเท่านั้น แอปยังใช้ OpenStreetMap ผ่าน `flutter_map` ไม่ได้ใช้ Google Maps SDK, ข้อมูล, โลโก้ หรือทรัพย์สินแบรนด์ และไม่มีความเกี่ยวข้องกับ Google

## วิธีใช้งาน

1. แตะช่อง **จาก** หรือ **ไป** เพื่อค้นหาสถานที่
2. หรือแตะแผนที่ค้างไว้แล้วเลือกว่าจะใช้จุดนั้นเป็นต้นทางหรือปลายทาง
3. กด **ค้นหาเส้นทาง**
4. เลือกการ์ดทางเลือก เช่น ขนส่งสาธารณะ รถเมล์ หรือ Taxi / เรียกรถ
5. หากเส้นทางมีช่วงแท็กซี่ สามารถกด Grab, Bolt หรือ LINE MAN ได้
6. ใช้ tab bar ด้านล่างเพื่อเปิดเส้นทางที่บันทึก ประวัติ และตั้งค่าข้อมูลส่วนตัว

## แหล่งข้อมูล

| ข้อมูล | แหล่งที่มา | หมายเหตุ |
|---|---|---|
| แผนที่และสถานที่ | OpenStreetMap / Nominatim | ส่งข้อความไปยัง public Nominatim เฉพาะเมื่อกดค้นหา มี cache ใน session |
| เส้นทางถนน | OSRM demo service | ส่งพิกัดต้นทาง/ปลายทางหลังผู้ใช้ยอมรับ disclosure และกดคำนวณ |
| รถเมล์ BMTA | OTP “Namtang” GTFS feed version `20230422` | static snapshot ภายใต้ CC BY 4.0; สร้าง asset ด้วย `tool/build_bus_network.py` |
| BTS/MRT/SRT | network graph ภายในแอป | static timetable estimates |
| แท็กซี่ | อัตราแบบช่วงระยะทางที่ประกาศใช้ในปี 2566 | ฐาน ฿35 ใช้กับรถขนาดเล็ก; รถขนาดใหญ่มีฐาน ฿40 และราคาจริงอาจมีรถติด ทางด่วน สนามบิน หรือค่าบริการอื่น |

GTFS snapshot ที่ใช้สร้าง asset:

<https://github.com/asiripanich/bangkok-gtfs/tree/fa103ca24d78fe628469c4ead31f9dcd8e5f3319/data/gtfs>

ข้อมูล Namtang เปิดโดย สนข. ภายใต้ [CC BY 4.0](https://namtang-api.otp.go.th/opendata) รายละเอียด attribution และการแปลงข้อมูลอยู่ใน [DATA_ATTRIBUTION.md](DATA_ATTRIBUTION.md) โดย compact graph จะตัด stop occurrence ที่ซ้ำใน pattern เดียวเพื่อหลีกเลี่ยงสถานะ loop ที่กำกวม

## ความเป็นส่วนตัวและบริการภายนอก

- การเก็บข้อมูลเสริมปิดเป็นค่าเริ่มต้น และแยก consent ระหว่าง Analytics, ประวัติในเครื่อง และเส้นทางที่บันทึก
- Firebase Analytics รับเฉพาะ event/aggregate parameters ที่ไม่รวมชื่อสถานที่ ข้อความค้นหา หรือพิกัดการเดินทางใน custom events; Firebase อาจประมวลผล IP, device metadata และ app-instance identifier หลังผู้ใช้ opt-in
- ประวัติในเครื่องเก็บ 90 วัน/สูงสุด 100 รายการ ส่วนเส้นทางที่บันทึกเก็บจนกว่าจะลบ/สูงสุด 50 รายการ
- ผู้ใช้ส่งออก JSON ถอน consent และลบข้อมูลได้จากแท็บ **ข้อมูล** ดูรายละเอียดใน [PRIVACY.md](PRIVACY.md)
- การค้นหาสถานที่จะส่ง **ข้อความที่พิมพ์** ไปยัง public Nominatim; แอปแสดง disclosure และลิงก์นโยบายในหน้าค้นหา
- การคำนวณเส้นทางถนนจะส่ง **พิกัดต้นทางและปลายทางอย่างแม่นยำ** ไปยัง public OSRM หลังผู้ใช้กดยอมรับใน dialog
- ผู้ให้บริการภายนอกอาจเห็น IP address และเก็บ request logs ตามนโยบายของตน แอปไม่ส่งชื่อหรือบัญชี Rot Duam เพราะไม่มีระบบบัญชีผู้ใช้
- นโยบาย Nominatim: <https://operations.osmfoundation.org/policies/nominatim/>
- ลิขสิทธิ์/เงื่อนไข OpenStreetMap: <https://www.openstreetmap.org/copyright>
- OSRM: <https://project-osrm.org/>

## ข้อจำกัดที่ต้องทราบ

- แอปนี้เป็น **journey planner** ไม่ใช่ระบบ turn-by-turn navigation หรือข้อมูลจราจรสดระดับ Google Maps
- ตำแหน่งรถเมล์ รถไฟ การยกเลิกเที่ยว และความล่าช้ายังไม่ใช่ real-time
- GTFS รถเมล์เป็น snapshot ปี 2023 เส้นทางจริงอาจเปลี่ยนแปลง ควรตรวจสอบกับ BMTA ก่อนเดินทาง
- ค่าโดยสารทุกประเภทเป็นค่าประมาณ
- Grab, Bolt และ LINE MAN ไม่มี public consumer booking API ที่นำมาใช้ได้โดยไม่เป็น partner แอปจึงเปิดหน้าทางการและคัดลอกพิกัดให้ผู้ใช้เลือกจุดรับ–ส่งและตรวจราคาจริงในแอปผู้ให้บริการ
- Nominatim ถูกจำกัดรวมทั้ง process ไม่เกินหนึ่งคำขอต่อวินาทีและไม่ทำ autocomplete; งาน production ควรตั้ง proxy/cache หรือใช้ hosted/self-hosted provider
- Public OSRM demo และ OpenStreetMap tile server ไม่มี production SLA และเหมาะกับ prototype/ปริมาณจำกัด งาน production ควรใช้ provider ที่มี SLA

## โครงสร้างสำคัญ

```text
lib/
├── data/
│   ├── bangkok_bus_data.dart
│   └── bangkok_network.dart
├── domain/
│   ├── bus_planner.dart
│   ├── journey.dart
│   ├── multimodal_planner.dart
│   ├── route_planner.dart
│   └── taxi_fare.dart
├── services/
│   ├── nominatim_service.dart
│   ├── osrm_service.dart
│   ├── journey_request_coordinator.dart
│   ├── privacy_controller.dart
│   ├── user_data_store.dart
│   ├── firebase_telemetry_client.dart
│   └── ride_hailing_links.dart
└── presentation/home_screen.dart
```

## พัฒนาและทดสอบ

ต้องใช้ Flutter stable และ Dart ตามที่ระบุใน `pubspec.yaml`

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

สร้าง Android APK:

```bash
flutter build apk --release
```

สำหรับ production ให้ชี้ไปยัง provider/self-hosted services ที่มี SLA:

```bash
flutter build apk --release \
  --dart-define=ROT_DUAM_NOMINATIM_URL=https://geocoder.example.com \
  --dart-define=ROT_DUAM_OSRM_URL=https://router.example.com \
  --dart-define=ROT_DUAM_TILE_URL=https://tiles.example.com/{z}/{x}/{y}.png
```

Nominatim endpoint ยังอ่านจาก `config/public-services.json` ผ่าน GitHub Raw ตอนค้นหาครั้งแรก เพื่อให้ผู้ดูแลสลับ endpoint ได้โดยไม่ต้องออก APK ใหม่ หาก remote config ใช้งานไม่ได้ แอปจึง fallback ไปยังค่า `ROT_DUAM_NOMINATIM_URL` ข้างต้น

สร้าง iOS แบบไม่ลงนามบน macOS:

```bash
flutter build ios --release --no-codesign
```

## GitHub Actions

Workflow `.github/workflows/mobile-ci.yml` ทำงานเมื่อ push เข้า `main`, pull request และ manual dispatch โดย:

1. ตรวจ format
2. รัน `flutter analyze`
3. รัน tests พร้อม coverage
4. build Android release APK
5. build iOS release แบบ unsigned บน macOS
6. upload artifacts

## License

ซอร์สโค้ด: GPL-3.0 — ดูที่ [LICENSE](LICENSE)

ข้อมูล OTP “Namtang” ที่แปลงเป็น bus asset: CC BY 4.0 — ดูที่ [DATA_ATTRIBUTION.md](DATA_ATTRIBUTION.md)

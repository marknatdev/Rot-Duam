# รถด่วน · Rot Duam

![หน้าจอแอปรถด่วนบนมือถือ](docs/app-preview.png)

แอปนำทางรถไฟในกรุงเทพฯ สำหรับค้นหาเส้นทางที่เร็วที่สุดระหว่างสถานี **BTS, MRT และ SRT** พร้อมเวลาเดินทาง จำนวนครั้งที่เปลี่ยนสาย และค่าโดยสารประมาณการ บนแผนที่ OpenStreetMap

โปรเจกต์นี้เป็นการสร้างใหม่ด้วย Flutter ที่ root ของ repository โดยไม่ใช้โครงสร้าง `mobile/`, `web/` หรือ backend เดิม

## จุดเด่น

- แผนที่รถไฟแบบโต้ตอบ ครอบคลุมสายหลักของ BTS, MRT และรถไฟชานเมือง SRT
- ค้นหาสถานีได้ทั้งภาษาไทย ภาษาอังกฤษ และรหัสสถานี
- Route engine แบบ Dijkstra คำนึงถึงเวลารอรถ เวลาเดินทาง และเวลาเปลี่ยนสาย
- แยกเส้นทางเป็นช่วง พร้อมจำนวนสถานี เวลา และผู้ให้บริการ
- คำนวณค่าโดยสารประมาณการแยกตามผู้ให้บริการ
- UI ภาษาไทยสไตล์ Apple: เน้นพื้นที่ว่าง กระจกเบลอ ตัวอักษรชัด และสี accent เดียว
- ทำงานแบบ offline สำหรับการคำนวณเส้นทาง ส่วนแผนที่พื้นหลังต้องใช้อินเทอร์เน็ต
- GitHub Actions ทดสอบ วิเคราะห์ และ build Android/iOS ทุก Pull Request

## เริ่มต้นใช้งาน

ต้องใช้ Flutter `3.41.7` หรือใหม่กว่า

```bash
flutter pub get
flutter run
```

## ตรวจสอบคุณภาพ

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build web --release
```

## Build มือถือ

### Android

```bash
flutter build apk --release
```

ไฟล์จะอยู่ที่ `build/app/outputs/flutter-apk/app-release.apk`

### iOS

ต้องใช้ macOS และ Xcode:

```bash
flutter build ios --release --no-codesign
```

GitHub Actions จะ build Android APK และ iOS `.app` แบบ unsigned แล้วอัปโหลดเป็น artifacts ให้อัตโนมัติ ดูที่แท็บ **Actions → Mobile CI**

## โครงสร้างใหม่

```text
lib/
├── data/          # ชุดข้อมูลสถานีและเส้นทางรถไฟกรุงเทพฯ
├── domain/        # models, fare policy และ route planner
└── presentation/  # UI แผนที่และตัวเลือกสถานี
test/              # unit tests และ widget tests
.github/workflows/ # test + Android/iOS builds
```

## วิธีคำนวณ

1. แต่ละสถานีและสายรถไฟถูกแปลงเป็นกราฟ
2. Route engine ใช้ Dijkstra เพื่อหาค่าเวลารวมน้อยที่สุด
3. น้ำหนักประกอบด้วยเวลารอเฉลี่ย เวลาเดินทางต่อช่วง และเวลาเปลี่ยนสาย
4. ค่าโดยสารคำนวณจากจำนวนสถานีตาม operator แล้วจำกัดเพดานราคา

> [!IMPORTANT]
> เวลาและค่าโดยสารในเวอร์ชันนี้เป็น **ค่าประมาณเพื่อการวางแผน** ไม่ใช่ข้อมูลสด และอัตราจริงอาจต่างออกไปตามส่วนต่อขยาย โปรโมชัน บัตรโดยสาร และประกาศของผู้ให้บริการ โปรดตรวจสอบข้อมูลล่าสุดก่อนเดินทาง

## แผนที่และสิทธิ์การใช้งาน

- Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)
- Source code ใช้สัญญาอนุญาต [GPL-3.0](LICENSE)

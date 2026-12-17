# BoltRate HUD (iOS Native PiP + ReplayKit OCR)

แอป iOS สำหรับคนขับ Bolt Driver ที่คำนวณ **ราคาต่อกิโลเมตร (บาท/กม.)** แบบอัตโนมัติและแสดงผลผ่านหน้าต่าง **Picture-in-Picture (PiP)** ลอยซ้อนทับแอป Bolt Driver ตลอดเวลา

## สูตรคำนวณ
$$\text{บาท/กม.} = \frac{\text{ยอดสุทธิ (บาท)}}{\text{ระยะทางไปรับ (km)} + \text{ระยะทางไปส่ง (km)}}$$

ตัวอย่าง: `45.20 / (0.4 + 3.2) = 45.20 / 3.6 = 12.56 บาท/กม.`

## โครงสร้างโปรเจกต์
- `project.yml` — ไฟล์ XcodeGen สำหรับสร้าง `BoltRateHUD.xcodeproj` (2 Targets: App + Broadcast Extension)
- `Shared/BoltOfferParser.swift` — ตัวแยกตัวเลขราคาและระยะทางจากข้อความ OCR (รองรับภาษาไทย/อังกฤษ และไม่สับสนกับโบนัส `+฿`)
- `Shared/AppGroupStore.swift` — สื่อสารข้อมูลแบบ Real-time ระหว่าง Broadcast Extension กับตัวแอปผ่าน App Group และ Darwin Notification
- `BoltRateBroadcast/SampleHandler.swift` — ReplayKit Broadcast Extension ใช้ Apple Vision OCR อ่านเฉพาะแถบด้านล่าง 55% ของจอ (ประหยัด RAM < 50 MB)
- `BoltRateHUD/PiP/HUDCardRenderer.swift` — วาดการ์ด HUD สีเข้มความคมชัดสูงพร้อมแถบสถานะความคุ้มค่า
- `BoltRateHUD/PiP/PiPHUDController.swift` — คุม `AVPictureInPictureController` ให้ลอยทับแอป Bolt Driver ได้ต่อเนื่อง
- `BoltRateHUD/ContentView.swift` — หน้าจอตั้งค่าเกณฑ์บาท/กม., ปุ่มเริ่มแชร์จอ, ปุ่มเปิด PiP และปุ่มจำลองใบงาน
- `.github/workflows/ios-build.yml` — Workflow สำหรับ Build ไฟล์ `.ipa` บน macOS Cloud (สำหรับผู้ใช้ Windows PC)

## วิธี Build จาก Windows PC และลง iPhone 18 Pro (iOS 27.2.1)
เนื่องจากบน Windows ไม่มี Xcode จึงใช้ GitHub Actions ช่วย Build ให้ฟรี:
1. อัปโหลดโฟลเดอร์นี้ขึ้น **GitHub Repository** ของคุณ
2. เข้าแท็บ **Actions** บน GitHub แล้วรัน Workflow `Build BoltRateHUD iOS IPA` (หรือรอให้รันอัตโนมัติหลัง Push)
3. ดาวน์โหลด Artifact ชื่อ `BoltRateHUD-unsigned-ipa` จะได้ไฟล์ `BoltRateHUD-unsigned.ipa`
4. ใช้โปรแกรม **Sideloadly** หรือ **AltStore** บน Windows PC เสียบสาย USB ต่อกับ iPhone 18 Pro เพื่อ Sign ด้วย Apple ID และติดตั้งลงเครื่อง
   > **หมายเหตุสำคัญเรื่อง App Group:** หากใช้ Apple ID ฟรีผ่าน Sideloadly ระบบอาจเปลี่ยน Bundle ID ให้อัตโนมัติ ให้ตรวจสอบว่าทั้ง Target หลักและ Extension ใช้ App Group เดียวกันในการ Sign (หรือใช้ Apple Developer Account)

## วิธีใช้งานก่อนออกวิ่ง
1. เปิดแอป **BoltRate HUD** -> กดปุ่มวงกลม **"แชร์หน้าจออ่านใบงาน"** แล้วเลือก `BoltRate Broadcast` -> กด Start Broadcast
2. กดปุ่ม **"เปิดหน้าต่างลอย (PiP)"**
3. ปัดออกจากแอปแล้วเปิด **Bolt Driver** — หน้าต่าง HUD จะลอยซ้อนอยู่บนจอ สามารถลากย้ายมุมได้ตามต้องการ
4. เมื่อมีงานใหม่เด้งขึ้นมา ตัวเลข **บาทต่อกิโลเมตร** จะอัปเดตให้อัตโนมัติทันที

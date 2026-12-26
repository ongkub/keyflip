# KeyFlip Auto

แอปแถบเมนูสำหรับแก้คำที่พิมพ์ด้วยผังคีย์บอร์ดผิดระหว่างไทย Kedmanee กับ ABC/US

แอปใช้ Rust core ผ่าน C ABI โดยตรง ไม่ต้องติดตั้ง Python หรือตัวช่วยภายนอก สร้างด้วย `bash app/build.sh --install` แล้วเปิด `~/Applications/KeyFlipAuto.app` และอนุญาต Accessibility เมื่อ macOS ถาม กด Shift สองครั้งติดกันเพื่อย้อนการแก้ (Backspace ลบตัวอักษรตามปกติ)

ข้อมูลอยู่ที่ `~/Library/Application Support/KeyFlipAuto/`: `settings.json` เก็บการตั้งค่า, `never.txt` เก็บคำที่ย้อน, `events.jsonl` เก็บเฉพาะรายการแปลง/ย้อน และ `stats.json` เก็บจำนวนรายวัน โมเดลส่วนตัววางเป็น `models/th.kfm` และ `models/en.kfm` (ใช้เมื่อมีครบทั้งคู่) หากไม่มีครบ แอปใช้โมเดลทั่วไปที่ฝังใน `Contents/Resources/models/`

ปิดจากเมนูแถบสถานะ > `ออก` ถอนการติดตั้งโดยปิดแอปแล้วลบ `~/Applications/KeyFlipAuto.app`; ลบโฟลเดอร์ข้อมูลเดียวกันหากต้องการล้างข้อมูลด้วย

## สร้างไฟล์ zip สำหรับเผยแพร่
รัน `bash app/package.sh` เพื่อสร้าง `dist/KeyFlip-macOS-beta-<version>.zip` สำหรับ macOS ทั้ง Apple Silicon และ Intel

## การ์ดนำทางเปิดสิทธิ์
`app/Sources/PermissionGuide.swift` · การ์ดอยู่ข้างการตั้งค่าระบบจนกว่าจะได้สิทธิ์: `allow` เปิดครั้งแรก, `again` หลังอัปเดต
(macOS ผูกสิทธิ์กับ cdhash ของรุ่นนั้น จึงจดไว้ใน `settings.json` ช่อง `trustedBuild`), `move` เมื่อเปิดจาก Downloads, `partial` เมื่อได้สิทธิ์แค่บางแอป
macOS 27.3 เปลี่ยนหน้านี้เป็น System & App Protection Override: ไม่มีสวิตช์ ลากแอปไปวางไม่ได้ (ลองแล้ว 2026-12-26) ต้องกด + เอง
ชื่อปุ่มในการ์ดคัดจาก `SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable` · ต้อง build ด้วย SDK 27.3 ขึ้นไป
ลองดูโดยไม่กระทบสิทธิ์ของ KeyFlip ที่ใช้อยู่: `bash app/tools/guidedemo.sh allow|again|partial|move` หรือวาดเป็นภาพ `bash app/tools/guidedemo.sh pictures <โฟลเดอร์>`

## ทดสอบพิมพ์จริง (สำหรับนักพัฒนา)
`app/tools/kftest.swift` กดปุ่มจริง (keycode) ลง TextEdit แล้วอ่านข้อความกลับมาเทียบ 9 เคส: แปลงไทย/อังกฤษ,
คำที่ถูกต้องไม่ถูกแตะ, Backspace ลบทีละตัว, ย้อนด้วย Shift สองครั้ง. ต้องรันจากโปรแกรมที่มีสิทธิ์ Accessibility และควร
สำรอง/ล้าง `never.txt` แล้วเปิดแอปใหม่ก่อนรัน (คำที่ถูกย้อนในรอบก่อนจะไม่ถูกแปลงอีก)
```
swiftc app/tools/kftest.swift -o /tmp/kftest && : > /tmp/kf.txt && /tmp/kftest /tmp/kf.txt        # ทุกเคส
/tmp/kftest /tmp/kf.txt ED                                                                       # เฉพาะเคส E, D
```

# เซิร์ฟเวอร์ของ AnySpace

AnySpace ต้องมีเซิร์ฟเวอร์ของเราเอง เพราะเซิร์ฟเวอร์สาธารณะของ RustDesk ไม่ยอมให้เชื่อมต่อถ้าฝั่งที่ควบคุมไม่ได้ล็อกอินบัญชี RustDesk และ RustDesk ระบุว่าเซิร์ฟเวอร์นั้นใช้สำหรับทดสอบเท่านั้น

## ต้องมี

- เครื่อง Linux ที่เปิดตลอดเวลาและมี IP สาธารณะคงที่ (เครื่องเล็กๆ 1 vCPU / 1 GB RAM ก็พอสำหรับทีม IT)
- Docker และ Docker Compose
- เปิดไฟร์วอลล์: TCP 21115, 21116, 21117 และ UDP 21116
- (แนะนำ) ชื่อโดเมน เช่น `anyspace.nhgspace.com` ชี้ไปที่ IP นั้น เพื่อจะย้ายเครื่องได้โดยไม่ต้อง build แอปใหม่

## ติดตั้ง

```sh
mkdir anyspace-server && cd anyspace-server
# คัดลอก docker-compose.yml จากโฟลเดอร์นี้มาไว้ที่นี่
docker compose up -d
cat data/id_ed25519.pub      # นี่คือ key ที่แอปต้องใช้ (เปิดเผยได้)
```

## ใส่ลงในแอป

ส่งชื่อเครื่อง (หรือ IP) และ key ให้ผู้ดูแล AnySpace เพื่อใส่ใน `src/anyspace_server.rs` (`HOST` และ `KEY`) แล้ว build ใหม่ ทุกเครื่องที่ติดตั้งตัวใหม่จะใช้เซิร์ฟเวอร์นี้เอง ไม่ต้องตั้งค่าที่เครื่อง

## ดูแล

- เก็บสำรอง `data/id_ed25519` (กุญแจลับ) ไว้ที่ปลอดภัย ถ้าหาย ต้อง build แอปใหม่และติดตั้งใหม่ทุกเครื่อง
- อัปเดต: เปลี่ยนเลขเวอร์ชันใน `docker-compose.yml` แล้ว `docker compose pull && docker compose up -d`
- ดู log: `docker logs anyspace-hbbs` และ `docker logs anyspace-hbbr`

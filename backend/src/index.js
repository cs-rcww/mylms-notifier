require('dotenv').config();
const express = require('express');
const cors = require('cors');
const { getUpcomingAssignments, getUserInfo } = require('./services/moodleService');
const { registerDevice, sendPush, checkAndNotifyAll, startNotificationCron } = require('./services/fcmService');


const app = express();
app.use(cors());
app.use(express.json());

function extractToken(req, res, next) {
  const auth = req.headers.authorization || '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : null;
  if (!token) {
    return res.status(401).json({ error: 'กรุณาเข้าสู่ระบบก่อนใช้งาน' });
  }
  req.moodleToken = token;
  next();
}

app.get('/api/me', extractToken, async (req, res) => {
  try {
    const user = await getUserInfo(req.moodleToken);
    res.json(user);
  } catch (err) {
    res.status(401).json({ error: 'Token ไม่ถูกต้องหรือหมดอายุ' });
  }
});

app.get('/api/assignments', extractToken, async (req, res) => {
  try {
    const tasks = await getUpcomingAssignments(req.moodleToken);
    res.json({ count: tasks.length, data: tasks });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ลงทะเบียน FCM Token ของเครื่องผู้ใช้
app.post('/api/notifications/register', extractToken, async (req, res) => {
  try {
    const { fcmToken } = req.body;
    if (!fcmToken) return res.status(400).json({ error: 'ไม่พบ fcmToken' });
    const result = await registerDevice(req.moodleToken, fcmToken);
    res.json({ ok: true, user: result });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ยิงทดสอบแจ้งเตือนทันที (ไม่ต้องรอเดดไลน์)
app.post('/api/notifications/test', extractToken, async (req, res) => {
  try {
    const { fcmToken } = req.body;
    if (!fcmToken) return res.status(400).json({ error: 'ไม่พบ fcmToken' });
    await sendPush(fcmToken, '🎉 ทดสอบแจ้งเตือน MyLMS', 'เชื่อมต่อ Firebase FCM สำเร็จแล้วครับ!');
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// เช็กสถานะเซิร์ฟเวอร์บน Cloud
app.get('/health', (req, res) => {
  res.json({ status: 'ok', time: new Date().toISOString() });
});

// ให้ External Cron (เช่น cron-job.org) ยิงมาสั่งเช็กงานได้ตลอด 24 ชม.
app.get('/api/cron/check', async (req, res) => {
  const secret = process.env.CRON_SECRET;
  if (secret && req.query.secret !== secret) {
    return res.status(403).json({ error: 'Forbidden' });
  }
  try {
    const summary = await checkAndNotifyAll();
    res.json({ ok: true, ...summary });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.listen(process.env.PORT || 3000, () => {
  console.log(`Backend running at http://localhost:${process.env.PORT || 3000}`);
  startNotificationCron();
});

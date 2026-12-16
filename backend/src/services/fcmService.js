const fs = require('fs');
const path = require('path');
const { initializeApp, cert } = require('firebase-admin/app');
const { getMessaging } = require('firebase-admin/messaging');
const { getFirestore } = require('firebase-admin/firestore');
const cron = require('node-cron');
const { getUpcomingAssignments, getUserInfo } = require('./moodleService');

const KEY_PATH = path.join(__dirname, '../../serviceAccountKey.json');

let isFirebaseReady = false;
let db = null;

// 1. เริ่มต้น Firebase Admin (รองรับทั้งไฟล์บนเครื่อง และ Env Var บน Cloud)
try {
  let serviceAccount = null;

  if (process.env.FIREBASE_SERVICE_ACCOUNT) {
    serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
  } else if (fs.existsSync(KEY_PATH)) {
    serviceAccount = require(KEY_PATH);
  }

  if (serviceAccount) {
    initializeApp({ credential: cert(serviceAccount) });
    db = getFirestore();
    isFirebaseReady = true;
    console.log('✅ Firebase Admin + Firestore พร้อมทำงานแล้ว');
  } else {
    console.warn('⚠️ ยังไม่พบ Firebase Key (ไม่พบทั้ง FIREBASE_SERVICE_ACCOUNT และ serviceAccountKey.json)');
  }
} catch (err) {
  console.error('❌ ตั้งค่า Firebase ไม่สำเร็จ:', err.message);
}

// 2. ลงทะเบียนรับแจ้งเตือนลง Firestore (Collection: subscribers)
async function registerDevice(moodleToken, fcmToken) {
  if (!isFirebaseReady) throw new Error('Firestore ยังไม่พร้อมใช้งาน');
  const user = await getUserInfo(moodleToken);
  const docRef = db.collection('subscribers').doc(String(user.userid));
  const snap = await docRef.get();
  const prevNotified = snap.exists ? snap.data().notifiedKeys || [] : [];

  await docRef.set({
    userid: user.userid,
    fullname: user.fullname,
    moodleToken,
    fcmToken,
    notifiedKeys: prevNotified,
    updatedAt: new Date().toISOString(),
  });

  return { userid: user.userid, fullname: user.fullname };
}

// 3. ส่ง Push Notification ไปยังเครื่องผู้ใช้
async function sendPush(fcmToken, title, body) {
  if (!isFirebaseReady) throw new Error('Firebase Messaging ยังไม่พร้อมใช้งาน');
  return getMessaging().send({
    token: fcmToken,
    notification: { title, body },
  });
}

// 4. เช็กงานค้างของผู้ใช้ทุกคนจาก Firestore และส่งแจ้งเตือน
async function checkAndNotifyAll() {
  if (!isFirebaseReady) return { checked: 0, sent: 0 };
  const snapshot = await db.collection('subscribers').get();
  const now = Date.now();
  let sentCount = 0;

  for (const doc of snapshot.docs) {
    const user = doc.data();
    if (!user.fcmToken || !user.moodleToken) continue;

    try {
      const tasks = await getUpcomingAssignments(user.moodleToken);
      const pending = tasks.filter((t) => !t.isSubmitted);
      const notifiedKeys = [...(user.notifiedKeys || [])];
      let hasUpdate = false;

      for (const task of pending) {
        const hoursLeft = (new Date(task.dueDate).getTime() - now) / (1000 * 60 * 60);
        let stage = null;

        if (hoursLeft > 0 && hoursLeft <= 3) stage = '3h';
        else if (hoursLeft > 3 && hoursLeft <= 24) stage = '24h';

        if (!stage) continue;

        const notifyKey = `${task.type}_${task.id}_${stage}`;
        if (notifiedKeys.includes(notifyKey)) continue;

        const label = task.type === 'quiz' ? 'QUIZ' : 'งาน';
        const timeText = stage === '3h' ? 'อีกไม่ถึง 3 ชม.!' : 'พรุ่งนี้ครบกำหนดส่ง';

        await sendPush(
          user.fcmToken,
          `⏰ [${label}] ${timeText}`,
          `${task.title} (${task.courseName})`
        );

        notifiedKeys.push(notifyKey);
        hasUpdate = true;
        sentCount++;
        console.log(`🔔 แจ้งเตือน ${user.fullname}: ${task.title} (${stage})`);
      }

      if (hasUpdate) {
        await doc.ref.update({
          notifiedKeys: notifiedKeys.slice(-200),
          lastCheckedAt: new Date().toISOString(),
        });
      }
    } catch (err) {
      console.error(`❌ เช็กแจ้งเตือนของ ${user.fullname} ไม่สำเร็จ:`, err.message);
    }
  }

  return { checked: snapshot.size, sent: sentCount };
}

// 5. Cron Job รันในเครื่อง (ทุก 15 นาที)
function startNotificationCron() {
  cron.schedule('*/15 * * * *', () => {
    console.log('⏱️ กำลังตรวจสอบกำหนดส่งงานจาก Firestore...');
    checkAndNotifyAll();
  });
  console.log('🚀 Notification Cron Job ทำงานแล้ว (เช็กทุก 15 นาที)');
}

module.exports = { registerDevice, sendPush, checkAndNotifyAll, startNotificationCron };

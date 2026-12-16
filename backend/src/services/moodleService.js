const axios = require('axios');

const ENDPOINT = `${process.env.MOODLE_URL}/webservice/rest/server.php`;

async function callMoodle(wsfunction, token, extraParams = {}) {
  const { data } = await axios.get(ENDPOINT, {
    params: {
      wstoken: token,
      wsfunction,
      moodlewsrestformat: 'json',
      ...extraParams,
    },
    timeout: 15000,
  });
  if (data.exception) throw new Error(data.message);
  return data;
}

async function getUserInfo(token) {
  const info = await callMoodle('core_webservice_get_site_info', token);
  return {
    userid: info.userid,
    fullname: info.fullname,
    username: info.username,
  };
}

async function getUpcomingAssignments(token) {
  const nowSec = Math.floor(Date.now() / 1000);
  const user = await getUserInfo(token);

  // ยิงดึง รายวิชา + Assignment + Quiz พร้อมกันเพื่อความเร็ว
  const [coursesRes, assignRes, quizRes] = await Promise.all([
    callMoodle('core_enrol_get_users_courses', token, { userid: user.userid }),
    callMoodle('mod_assign_get_assignments', token),
    callMoodle('mod_quiz_get_quizzes_by_courses', token).catch(() => ({ quizzes: [] })),
  ]);

  // สร้าง Map จับคู่ courseId -> ชื่อวิชา (เพราะ Quiz API ส่งมาแค่เลข courseId)
  const courseMap = {};
  for (const c of coursesRes || []) {
    courseMap[c.id] = c.fullname;
  }

  const upcoming = [];

  // 1. รวมรายการ Assignment ที่ยังไม่เลยกำหนดส่ง
  for (const course of assignRes.courses || []) {
    if (!courseMap[course.id]) courseMap[course.id] = course.fullname;
    for (const a of course.assignments || []) {
      if (a.duedate && a.duedate > nowSec) {
        upcoming.push({
          id: a.id,
          type: 'assignment',
          courseName: course.fullname,
          title: a.name,
          descriptionHtml: a.intro || '<p>ไม่มีรายละเอียดเพิ่มเติม</p>',
          dueDate: new Date(a.duedate * 1000).toISOString(),
          dueTimestamp: a.duedate,
          attachments: (a.introattachments || []).map((f) => ({
            filename: f.filename,
            url: `${f.fileurl}?token=${token}`,
          })),
        });
      }
    }
  }

  // 2. รวมรายการ Quiz ที่ยังไม่ปิดรับคำตอบ (timeclose > ปัจจุบัน)
  for (const q of quizRes.quizzes || []) {
    if (q.timeclose && q.timeclose > nowSec) {
      upcoming.push({
        id: q.id,
        type: 'quiz',
        courseName: courseMap[q.course] || 'รายวิชาทั่วไป',
        title: q.name,
        descriptionHtml: q.intro || '<p>ไม่มีรายละเอียดเพิ่มเติม</p>',
        dueDate: new Date(q.timeclose * 1000).toISOString(),
        dueTimestamp: q.timeclose,
        attachments: [],
      });
    }
  }

  // 3. เช็กสถานะการส่งงาน / การทำ Quiz ของแต่ละรายการ
  await Promise.all(
    upcoming.map(async (item) => {
      try {
        if (item.type === 'assignment') {
          const statusRes = await callMoodle('mod_assign_get_submission_status', token, {
            assignid: item.id,
          });
          item.isSubmitted = statusRes?.lastattempt?.submission?.status === 'submitted';
        } else if (item.type === 'quiz') {
          const attemptRes = await callMoodle('mod_quiz_get_user_attempts', token, {
            quizid: item.id,
            userid: user.userid,
            status: 'finished',
          });
          item.isSubmitted = (attemptRes.attempts || []).length > 0;
        }
      } catch {
        item.isSubmitted = false;
      }
    })
  );

  // เรียงรวมกันตามกำหนดส่งที่ใกล้ที่สุดก่อน
  return upcoming.sort((a, b) => a.dueTimestamp - b.dueTimestamp);
}

module.exports = { getUpcomingAssignments, getUserInfo };

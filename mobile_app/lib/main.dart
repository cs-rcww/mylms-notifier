import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'firebase_options.dart';
import 'login_screen.dart';
import 'notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MyLmsApp());
}

class MyLmsApp extends StatelessWidget {
  const MyLmsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyLMS Notifier',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final _storage = const FlutterSecureStorage();
  String? _token;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _checkToken();
  }

  Future<void> _checkToken() async {
    final token = await _storage.read(key: 'moodle_token');
    setState(() {
      _token = token;
      _loading = false;
    });
  }

  Future<void> _logout() async {
    await _storage.delete(key: 'moodle_token');
    setState(() => _token = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_token == null || _token!.isEmpty) {
      return LoginScreen(onLoginSuccess: _checkToken);
    }
    return AssignmentListScreen(token: _token!, onLogout: _logout);
  }
}

class AttachmentFile {
  final String filename;
  final String url;

  AttachmentFile({required this.filename, required this.url});

  factory AttachmentFile.fromJson(Map<String, dynamic> json) {
    return AttachmentFile(
      filename: json['filename'] ?? 'ไฟล์แนบ',
      url: json['url'] ?? '',
    );
  }
}

class Assignment {
  final int id;
  final String type; // 'assignment' หรือ 'quiz'
  final String courseName;
  final String title;
  final String descriptionHtml;
  final DateTime dueDate;
  final bool isSubmitted;
  final List<AttachmentFile> attachments;

  Assignment({
    required this.id,
    required this.type,
    required this.courseName,
    required this.title,
    required this.descriptionHtml,
    required this.dueDate,
    required this.isSubmitted,
    required this.attachments,
  });

  bool get isQuiz => type == 'quiz';

  factory Assignment.fromJson(Map<String, dynamic> json) {
    final rawFiles = (json['attachments'] as List?) ?? [];
    return Assignment(
      id: json['id'],
      type: json['type'] ?? 'assignment',
      courseName: json['courseName'] ?? '-',
      title: json['title'] ?? 'ไม่มีชื่องาน',
      descriptionHtml: json['descriptionHtml'] ?? '<p>ไม่มีรายละเอียดเพิ่มเติม</p>',
      dueDate: DateTime.parse(json['dueDate']).toLocal(),
      isSubmitted: json['isSubmitted'] ?? false,
      attachments: rawFiles.map((f) => AttachmentFile.fromJson(f)).toList(),
    );
  }
}

class DashboardData {
  final String fullName;
  final List<Assignment> tasks;

  DashboardData({required this.fullName, required this.tasks});
}

enum TaskFilter { pending, all, submitted }

class AssignmentListScreen extends StatefulWidget {
  final String token;
  final VoidCallback onLogout;

  const AssignmentListScreen({
    super.key,
    required this.token,
    required this.onLogout,
  });

  @override
  State<AssignmentListScreen> createState() => _AssignmentListScreenState();
}

class _AssignmentListScreenState extends State<AssignmentListScreen> {
  // ถ้าทดสอบบน Android Emulator ให้เปลี่ยน localhost เป็น 10.0.2.2
  static const String baseUrl = 'https://mylms-notifier.onrender.com';
  late Future<DashboardData> _futureData;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  TaskFilter _filter = TaskFilter.pending;
  String? _selectedCourse; // null = ทุกรายวิชา
  DateTime? _selectedDate; // null = ทุกวัน

  @override
  void initState() {
    super.initState();
    _futureData = _fetchDashboard();
    NotificationService.listenForeground(context); // ดักรับแจ้งเตือนขณะเปิดแอป
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // 👉 ฟังก์ชันขอสิทธิ์ ลงทะเบียน FCM Token และยิงทดสอบแจ้งเตือน
  Future<void> _setupAndTestNotification() async {
    try {
      final fcmToken = await NotificationService.registerAndGetToken(
        baseUrl: baseUrl,
        moodleToken: widget.token,
      );
      if (fcmToken == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('กรุณากดอนุญาต (Allow) การแจ้งเตือนในเบราว์เซอร์')),
          );
        }
        return;
      }
      await NotificationService.sendTestPush(
        baseUrl: baseUrl,
        moodleToken: widget.token,
        fcmToken: fcmToken,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ เปิดการแจ้งเตือนและส่งข้อความทดสอบแล้ว!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('เกิดข้อผิดพลาด: $e')),
        );
      }
    }
  }

  Future<DashboardData> _fetchDashboard() async {
    final headers = {'Authorization': 'Bearer ${widget.token}'};
    final responses = await Future.wait([
      http.get(Uri.parse('$baseUrl/api/me'), headers: headers),
      http.get(Uri.parse('$baseUrl/api/assignments'), headers: headers),
    ]);

    if (responses[0].statusCode == 401 || responses[1].statusCode == 401) {
      widget.onLogout();
      throw Exception('เซสชันหมดอายุ กรุณาเข้าสู่ระบบใหม่');
    }
    if (responses[1].statusCode != 200) {
      throw Exception('โหลดรายการงานไม่สำเร็จ (${responses[1].statusCode})');
    }

    String fullName = 'นักศึกษา';
    if (responses[0].statusCode == 200) {
      final me = jsonDecode(responses[0].body);
      fullName = me['fullname'] ?? 'นักศึกษา';
    }

    final body = jsonDecode(responses[1].body);
    final List items = body['data'] ?? [];
    final tasks = items.map((e) => Assignment.fromJson(e)).toList();

    return DashboardData(fullName: fullName, tasks: tasks);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
      helpText: 'เลือกวันที่กำหนดส่ง',
      cancelText: 'ยกเลิก',
      confirmText: 'ตกลง',
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedCourse = null;
      _selectedDate = null;
      _filter = TaskFilter.all;
    });
  }

  String _countdownText(DateTime due) {
    final diff = due.difference(DateTime.now());
    if (diff.isNegative) return 'เลยกำหนดส่ง';
    if (diff.inDays >= 1) {
      final hours = diff.inHours % 24;
      return 'เหลือ ${diff.inDays} วัน $hours ชม.';
    }
    if (diff.inHours >= 1) {
      final mins = diff.inMinutes % 60;
      return 'เหลือ ${diff.inHours} ชม. $mins นาที';
    }
    return 'เหลือ ${diff.inMinutes} นาที!';
  }

  Color _urgencyColor(Assignment task) {
    if (task.isSubmitted) return Colors.green;
    final hoursLeft = task.dueDate.difference(DateTime.now()).inHours;
    if (hoursLeft < 24) return Colors.red;
    if (hoursLeft < 72) return Colors.orange;
    return Colors.indigo;
  }

  String _formatDate(DateTime dt) => DateFormat('dd/MM/yyyy HH:mm').format(dt);
  String _formatDateOnly(DateTime dt) => DateFormat('dd/MM/yyyy').format(dt);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MyLMS Notifier'),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_active),
            tooltip: 'เปิดและทดสอบแจ้งเตือน',
            onPressed: _setupAndTestNotification,
          ),
          IconButton(
            icon: const Icon(Icons.calendar_month),
            tooltip: 'เลือกวันที่กำหนดส่ง',
            onPressed: _pickDate,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'รีเฟรช',
            onPressed: () => setState(() => _futureData = _fetchDashboard()),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'ออกจากระบบ',
            onPressed: widget.onLogout,
          ),
        ],
      ),
      body: FutureBuilder<DashboardData>(
        future: _futureData,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('เกิดข้อผิดพลาด: ${snapshot.error}', textAlign: TextAlign.center),
              ),
            );
          }

          final data = snapshot.data!;
          final totalPending = data.tasks.where((t) => !t.isSubmitted).length;

          final courses = data.tasks.map((t) => t.courseName).toSet().toList()..sort();
          final activeCourse = courses.contains(_selectedCourse) ? _selectedCourse : null;
          final query = _searchQuery.trim().toLowerCase();

          final baseFiltered = data.tasks.where((t) {
            final matchCourse = activeCourse == null || t.courseName == activeCourse;
            final matchSearch = query.isEmpty ||
                t.title.toLowerCase().contains(query) ||
                t.courseName.toLowerCase().contains(query);
            final matchDate = _selectedDate == null || _isSameDay(t.dueDate, _selectedDate!);
            return matchCourse && matchSearch && matchDate;
          }).toList();

          final pendingCount = baseFiltered.where((t) => !t.isSubmitted).length;

          final filtered = baseFiltered.where((t) {
            if (_filter == TaskFilter.pending) return !t.isSubmitted;
            if (_filter == TaskFilter.submitted) return t.isSubmitted;
            return true;
          }).toList();

          final hasActiveFilters =
              query.isNotEmpty || activeCourse != null || _selectedDate != null;

          return RefreshIndicator(
            onRefresh: () async => setState(() => _futureData = _fetchDashboard()),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // การ์ดสรุปด้านบน
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.indigo.shade50,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 24,
                        backgroundColor: Colors.indigo,
                        child: Icon(Icons.person, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'สวัสดี, ${data.fullName}',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              totalPending == 0
                                  ? 'เย้! ไม่มีงานค้างเลย 🎉'
                                  : 'คุณมีงาน/Quiz ที่ยังไม่ส่งทั้งหมด $totalPending รายการ',
                              style: TextStyle(
                                color: totalPending == 0 ? Colors.green.shade700 : Colors.red.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ช่องค้นหาชื่องาน / ชื่อวิชา
                TextField(
                  controller: _searchController,
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: 'ค้นหาชื่องาน, Quiz หรือชื่อวิชา...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            tooltip: 'ล้างคำค้นหา',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 10),

                // แถวตัวกรอง: รายวิชา + ปุ่มกดเลือกวันที่
                Row(
                  children: [
                    if (courses.isNotEmpty)
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String?>(
                          value: activeCourse,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'รายวิชา',
                            prefixIcon: const Icon(Icons.book_outlined),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('ทุกรายวิชา'),
                            ),
                            ...courses.map(
                              (course) => DropdownMenuItem<String?>(
                                value: course,
                                child: Text(course, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          ],
                          onChanged: (value) => setState(() => _selectedCourse = value),
                        ),
                      ),
                    if (courses.isNotEmpty) const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: InkWell(
                        onTap: _pickDate,
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'วันที่ส่ง',
                            prefixIcon: const Icon(Icons.calendar_today, size: 18),
                            suffixIcon: _selectedDate != null
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    tooltip: 'แสดงทุกวัน',
                                    onPressed: () => setState(() => _selectedDate = null),
                                  )
                                : null,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          ),
                          child: Text(
                            _selectedDate == null ? 'ทุกวัน' : _formatDateOnly(_selectedDate!),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: _selectedDate != null ? FontWeight.bold : FontWeight.normal,
                              color: _selectedDate != null ? Colors.indigo : Colors.grey.shade700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // แถบปุ่มกรองสถานะ
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text('ยังไม่ส่ง ($pendingCount)'),
                      selected: _filter == TaskFilter.pending,
                      onSelected: (_) => setState(() => _filter = TaskFilter.pending),
                    ),
                    ChoiceChip(
                      label: Text('ทั้งหมด (${baseFiltered.length})'),
                      selected: _filter == TaskFilter.all,
                      onSelected: (_) => setState(() => _filter = TaskFilter.all),
                    ),
                    ChoiceChip(
                      label: Text('ส่งแล้ว (${baseFiltered.length - pendingCount})'),
                      selected: _filter == TaskFilter.submitted,
                      onSelected: (_) => setState(() => _filter = TaskFilter.submitted),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // รายการงานและ Quiz
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Column(
                      children: [
                        const Text('ไม่พบรายการที่ตรงกับเงื่อนไข 🎉'),
                        if (hasActiveFilters) ...[
                          const SizedBox(height: 10),
                          TextButton.icon(
                            icon: const Icon(Icons.filter_alt_off),
                            label: const Text('ล้างตัวกรองทั้งหมด'),
                            onPressed: _clearAllFilters,
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  ...filtered.map((task) {
                    final color = _urgencyColor(task);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: color.withOpacity(0.35), width: 1.2),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        title: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                color: task.isQuiz ? Colors.purple.shade100 : Colors.blue.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                task.isQuiz ? 'QUIZ' : 'งาน',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: task.isQuiz ? Colors.purple.shade800 : Colors.blue.shade800,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(task.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(task.courseName, style: TextStyle(color: Colors.grey.shade700)),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: () => setState(() => _selectedDate = task.dueDate),
                              child: Row(
                                children: [
                                  Icon(Icons.access_time, size: 15, color: color),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      task.isSubmitted
                                          ? 'ทำ/ส่งแล้ว • ${_formatDate(task.dueDate)}'
                                          : '${_countdownText(task.dueDate)} (${_formatDate(task.dueDate)})',
                                      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              task.isSubmitted ? Icons.check_circle : Icons.pending_actions,
                              color: color,
                            ),
                            if (task.attachments.isNotEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Icon(Icons.attach_file, size: 16, color: Colors.grey),
                              ),
                          ],
                        ),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => AssignmentDetailScreen(task: task)),
                          );
                        },
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }
}

class AssignmentDetailScreen extends StatelessWidget {
  final Assignment task;
  const AssignmentDetailScreen({super.key, required this.task});

  Future<void> _openAttachment(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ไม่สามารถเปิดไฟล์แนบได้')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dueText = DateFormat('dd/MM/yyyy HH:mm').format(task.dueDate);
    return Scaffold(
      appBar: AppBar(title: Text(task.isQuiz ? 'รายละเอียด Quiz' : 'รายละเอียดงาน')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                Chip(
                  label: Text(task.isQuiz ? 'QUIZ' : 'งาน'),
                  backgroundColor: task.isQuiz ? Colors.purple.shade100 : Colors.blue.shade100,
                ),
                Chip(
                  label: Text(task.isSubmitted ? 'ทำ/ส่งแล้ว' : 'ยังไม่ส่ง'),
                  backgroundColor: task.isSubmitted ? Colors.green.shade100 : Colors.orange.shade100,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(task.courseName, style: TextStyle(color: Colors.grey.shade700)),
            const SizedBox(height: 4),
            Text(task.title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('กำหนดส่ง: $dueText', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.redAccent)),
            const Divider(height: 24),
            const Text('สิ่งที่ต้องทำ:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            HtmlWidget(task.descriptionHtml),
            if (task.attachments.isNotEmpty) ...[
              const Divider(height: 28),
              const Text('ไฟล์แนบจากอาจารย์:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...task.attachments.map(
                (file) => Card(
                  child: ListTile(
                    leading: const Icon(Icons.insert_drive_file, color: Colors.indigo),
                    title: Text(file.filename),
                    trailing: const Icon(Icons.open_in_new),
                    onTap: () => _openAttachment(context, file.url),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

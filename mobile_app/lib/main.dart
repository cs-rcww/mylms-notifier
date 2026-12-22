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
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E3A8A),
          surface: const Color(0xFFF8FAFC),
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1E3A8A),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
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
    NotificationService.listenForeground(context);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _setupAndTestNotification() async {
    try {
      final fcmToken = await NotificationService.registerAndGetToken(
        baseUrl: baseUrl,
        moodleToken: widget.token,
      );
      if (fcmToken == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('กรุณากดอนุญาต (Allow) การแจ้งเตือนในอุปกรณ์'),
            ),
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
          const SnackBar(
            content: Text('✅ เปิดการแจ้งเตือนและส่งข้อความทดสอบแล้ว!'),
          ),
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
    if (task.isSubmitted) return const Color(0xFF10B981);
    final hoursLeft = task.dueDate.difference(DateTime.now()).inHours;
    if (hoursLeft < 24) return const Color(0xFFEF4444);
    if (hoursLeft < 72) return const Color(0xFFF59E0B);
    return const Color(0xFF4F46E5);
  }

  String _formatDate(DateTime dt) => DateFormat('dd/MM/yyyy HH:mm').format(dt);
  String _formatDateOnly(DateTime dt) => DateFormat('dd/MM/yyyy').format(dt);

  Widget _buildHeaderIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    );
  }

  Widget _buildStatPill({
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
                    const SizedBox(height: 12),
                    Text(
                      'เกิดข้อผิดพลาด: ${snapshot.error}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => setState(() => _futureData = _fetchDashboard()),
                      icon: const Icon(Icons.refresh),
                      label: const Text('ลองใหม่อีกครั้ง'),
                    ),
                  ],
                ),
              ),
            );
          }

          final data = snapshot.data!;
          final now = DateTime.now();
          final totalPending = data.tasks.where((t) => !t.isSubmitted).length;
          final totalUrgent = data.tasks
              .where((t) => !t.isSubmitted && t.dueDate.difference(now).inHours < 24)
              .length;
          final totalSubmitted = data.tasks.where((t) => t.isSubmitted).length;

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
              padding: EdgeInsets.zero,
              children: [
                // 1. Gradient Header + ปุ่มควบคุม + 3 กล่องสรุปสถานะ
                Container(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    MediaQuery.of(context).padding.top + 16,
                    20,
                    22,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF2563EB)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MyLMS Notifier 👋',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  data.fullName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildHeaderIconButton(
                            icon: Icons.notifications_active_outlined,
                            tooltip: 'เปิดและทดสอบแจ้งเตือน',
                            onPressed: _setupAndTestNotification,
                          ),
                          const SizedBox(width: 6),
                          _buildHeaderIconButton(
                            icon: Icons.refresh_rounded,
                            tooltip: 'รีเฟรชข้อมูล',
                            onPressed: () => setState(() => _futureData = _fetchDashboard()),
                          ),
                          const SizedBox(width: 6),
                          _buildHeaderIconButton(
                            icon: Icons.logout_rounded,
                            tooltip: 'ออกจากระบบ',
                            onPressed: widget.onLogout,
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          _buildStatPill(
                            label: 'งานค้าง',
                            value: '$totalPending',
                            valueColor: Colors.white,
                          ),
                          const SizedBox(width: 10),
                          _buildStatPill(
                            label: 'ด่วน < 24 ชม.',
                            value: '$totalUrgent',
                            valueColor: totalUrgent > 0
                                ? const Color(0xFFFCA5A5)
                                : Colors.white,
                          ),
                          const SizedBox(width: 10),
                          _buildStatPill(
                            label: 'ส่งแล้ว',
                            value: '$totalSubmitted',
                            valueColor: const Color(0xFF86EFAC),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // 2. ช่องค้นหา + ตัวกรองรายวิชา/วันที่ + ปุ่มกรองสถานะ
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ช่องค้นหาแบบ Pill Shape
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _searchController,
                          onChanged: (val) => setState(() => _searchQuery = val),
                          decoration: InputDecoration(
                            hintText: 'ค้นหาชื่องาน, Quiz หรือชื่อวิชา...',
                            hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B)),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 20),
                                    tooltip: 'ล้างคำค้นหา',
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // แถวตัวกรอง: รายวิชา + เลือกวันที่
                      Row(
                        children: [
                          if (courses.isNotEmpty)
                            Expanded(
                              flex: 3,
                              child: DropdownButtonFormField<String?>(
                                value: activeCourse,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: Colors.white,
                                  labelText: 'รายวิชา',
                                  prefixIcon: const Icon(Icons.book_outlined, size: 19),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(color: Color(0xFF1E3A8A)),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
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
                              borderRadius: BorderRadius.circular(14),
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: Colors.white,
                                  labelText: 'วันที่ส่ง',
                                  prefixIcon: const Icon(Icons.calendar_today_rounded, size: 17),
                                  suffixIcon: _selectedDate != null
                                      ? IconButton(
                                          icon: const Icon(Icons.close, size: 17),
                                          tooltip: 'แสดงทุกวัน',
                                          onPressed: () => setState(() => _selectedDate = null),
                                        )
                                      : null,
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                ),
                                child: Text(
                                  _selectedDate == null ? 'ทุกวัน' : _formatDateOnly(_selectedDate!),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _selectedDate != null
                                        ? FontWeight.w700
                                        : FontWeight.normal,
                                    color: _selectedDate != null
                                        ? const Color(0xFF1E3A8A)
                                        : const Color(0xFF475569),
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
                            selectedColor: const Color(0xFFDBEAFE),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _filter == TaskFilter.pending
                                  ? const Color(0xFF1E3A8A)
                                  : const Color(0xFF475569),
                            ),
                            onSelected: (_) => setState(() => _filter = TaskFilter.pending),
                          ),
                          ChoiceChip(
                            label: Text('ทั้งหมด (${baseFiltered.length})'),
                            selected: _filter == TaskFilter.all,
                            selectedColor: const Color(0xFFDBEAFE),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _filter == TaskFilter.all
                                  ? const Color(0xFF1E3A8A)
                                  : const Color(0xFF475569),
                            ),
                            onSelected: (_) => setState(() => _filter = TaskFilter.all),
                          ),
                          ChoiceChip(
                            label: Text('ส่งแล้ว (${baseFiltered.length - pendingCount})'),
                            selected: _filter == TaskFilter.submitted,
                            selectedColor: const Color(0xFFD1FAE5),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _filter == TaskFilter.submitted
                                  ? const Color(0xFF065F46)
                                  : const Color(0xFF475569),
                            ),
                            onSelected: (_) => setState(() => _filter = TaskFilter.submitted),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // 3. รายการงานและ Quiz
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
                    child: Column(
                      children: [
                        Icon(
                          Icons.task_alt_rounded,
                          size: 56,
                          color: Colors.indigo.withValues(alpha: 0.35),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'ไม่พบรายการที่ตรงกับเงื่อนไข 🎉',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                        if (hasActiveFilters) ...[
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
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
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AssignmentDetailScreen(task: task),
                            ),
                          );
                        },
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              // แถบสีบอกความเร่งด่วนด้านซ้าย
                              Container(
                                width: 6,
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: const BorderRadius.horizontal(
                                    left: Radius.circular(18),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // แถวบน: ประเภท + ชื่อวิชา + ป้ายนับถอยหลัง/ส่งแล้ว
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: task.isQuiz
                                                  ? const Color(0xFFF3E8FF)
                                                  : const Color(0xFFDBEAFE),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              task.isQuiz ? 'QUIZ' : 'งาน',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: task.isQuiz
                                                    ? const Color(0xFF7E22CE)
                                                    : const Color(0xFF1D4ED8),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              task.courseName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF64748B),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: color.withValues(alpha: 0.12),
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              task.isSubmitted
                                                  ? 'ส่งแล้ว ✓'
                                                  : _countdownText(task.dueDate),
                                              style: TextStyle(
                                                color: color,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),

                                      // ชื่องาน
                                      Text(
                                        task.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: task.isSubmitted
                                              ? const Color(0xFF94A3B8)
                                              : const Color(0xFF0F172A),
                                          decoration: task.isSubmitted
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                      ),
                                      const SizedBox(height: 10),

                                      // แถวล่าง: วันกำหนดส่ง (แตะเพื่อกรองตามวันได้) + ไฟล์แนบ
                                      Row(
                                        children: [
                                          InkWell(
                                            onTap: () =>
                                                setState(() => _selectedDate = task.dueDate),
                                            borderRadius: BorderRadius.circular(6),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.schedule_rounded,
                                                  size: 15,
                                                  color: color,
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  'ส่งภายใน ${_formatDate(task.dueDate)}',
                                                  style: const TextStyle(
                                                    fontSize: 12.5,
                                                    color: Color(0xFF475569),
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const Spacer(),
                                          if (task.attachments.isNotEmpty)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 3,
                                              ),
                                              margin: const EdgeInsets.only(right: 4),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF1F5F9),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.attach_file_rounded,
                                                    size: 13,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    '${task.attachments.length}',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w600,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                            color: Color(0xFF94A3B8),
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                const SizedBox(height: 24),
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
      appBar: AppBar(
        title: Text(task.isQuiz ? 'รายละเอียด Quiz' : 'รายละเอียดงาน'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // การ์ดข้อมูลหลัก
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: task.isQuiz
                              ? const Color(0xFFF3E8FF)
                              : const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          task.isQuiz ? 'QUIZ' : 'งาน',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: task.isQuiz
                                ? const Color(0xFF7E22CE)
                                : const Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: task.isSubmitted
                              ? const Color(0xFFD1FAE5)
                              : const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          task.isSubmitted ? 'ทำ/ส่งแล้ว ✓' : 'ยังไม่ส่ง',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: task.isSubmitted
                                ? const Color(0xFF065F46)
                                : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    task.courseName,
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    task.title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.schedule_rounded,
                          size: 16,
                          color: Color(0xFFDC2626),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'กำหนดส่ง: $dueText',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFDC2626),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // การ์ดรายละเอียด HTML
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'สิ่งที่ต้องทำ',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 10),
                  HtmlWidget(task.descriptionHtml),
                ],
              ),
            ),

            // การ์ดไฟล์แนบจากอาจารย์
            if (task.attachments.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'ไฟล์แนบจากอาจารย์',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              ...task.attachments.map(
                (file) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.insert_drive_file_rounded,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                    title: Text(
                      file.filename,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _openAttachment(context, file.url),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    // Initialize Firebase
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    print('✅ Firebase initialized successfully!');
  } catch (e, stack) {
    print('🔥 Firebase initialization error: $e');
    print(stack);
  }

  runApp(const MyApp());
}

// NOTE: qr_code_tools removed from this project

/// Global theme notifier so the toggle in WelcomePage controls app theme
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          title: 'QR Tool',
          themeMode: mode,
          theme: ThemeData(
            brightness: Brightness.light,
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xFFF6F8FB),
            appBarTheme: const AppBarTheme(elevation: 2, centerTitle: true),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
              ),
            ),
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.teal,
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xFF0B1020),
            appBarTheme: const AppBarTheme(elevation: 2, centerTitle: true),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
              ),
            ),
          ),
          home: const WelcomePage(),
        );
      },
    );
  }
}

/* ------------------------------
   Data model + storage helpers
   ------------------------------ */
class Member {
  String id;
  String name;
  String phone;
  String age;
  String? gender; // ፆታ
  String? nationality; // ዜግነት
  String? marital; // ዋሕስ
  String? occupation; // ስራሕ
  String? photo; // base64-encoded image (nullable)

  Member({
    required this.id,
    required this.name,
    required this.phone,
    required this.age,
    this.gender,
    this.nationality,
    this.marital,
    this.occupation,
    this.photo,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'phone': phone,
        'age': age,
        'gender': gender,
        'nationality': nationality,
        'marital': marital,
        'occupation': occupation,
        'photo': photo,
      };

  factory Member.fromMap(Map<String, dynamic> m) => Member(
        id: '${m['id'] ?? ''}',
        name: '${m['name'] ?? ''}',
        phone: '${m['phone'] ?? ''}',
        age: '${m['age'] ?? ''}',
        gender: m['gender'] is String && (m['gender'] as String).isNotEmpty
            ? m['gender'] as String
            : null,
        nationality: m['nationality'] is String &&
                (m['nationality'] as String).isNotEmpty
            ? m['nationality'] as String
            : null,
        marital: m['marital'] is String && (m['marital'] as String).isNotEmpty
            ? m['marital'] as String
            : null,
        occupation:
            m['occupation'] is String && (m['occupation'] as String).isNotEmpty
                ? m['occupation'] as String
                : null,
        photo: m['photo'] is String && (m['photo'] as String).isNotEmpty
            ? m['photo'] as String
            : null,
      );
}

class MemberStorage {
  static const String _key = 'members';

  static Future<List<Member>> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => Member.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Member> members) async {
    final sp = await SharedPreferences.getInstance();
    final raw = jsonEncode(members.map((m) => m.toMap()).toList());
    await sp.setString(_key, raw);
  }
}

/* ------------------------------
   Scan history storage
   ------------------------------ */
class ScanHistoryStorage {
  static const String _key = 'scan_history';
  static const int maxEntries = 200;

  static Future<List<Map<String, dynamic>>> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Map<String, dynamic>> entries) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, jsonEncode(entries));
  }

  static Future<void> add(Member m) async {
    final entries = await load();
    final now = DateTime.now().toIso8601String();
    final e = {...m.toMap(), 'scannedAt': now};
    // remove existing with same id to keep newest first
    entries.removeWhere((x) => (x['id'] ?? '') == m.id);
    entries.insert(0, e);
    if (entries.length > maxEntries) {
      entries.removeRange(maxEntries, entries.length);
    }
    await save(entries);
  }

  static Future<void> clear() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_key);
  }
}

/* ------------------------------
   App-wide signing and encoding
   ------------------------------ */
class AppCodec {
  static const String appSource = 'a_b_app';
  static const int schemaVersion = 1;
  static const String secretKey = 'replace_with_a_strong_secret_here';

  static String _sign(String v, String src, String data) {
    final msg = '$v|$src|$data';
    final hmac = Hmac(sha256, utf8.encode(secretKey));
    final digest = hmac.convert(utf8.encode(msg));
    return base64UrlEncode(digest.bytes);
  }

  // NOTE: photo is intentionally excluded from QR payload to keep QRs small
  static String encodeMember(Member m) {
    final dataMap = {
      'id': m.id,
      'name': m.name,
      'phone': m.phone,
      'age': m.age,
      'gender': m.gender,
      'nationality': m.nationality,
      'marital': m.marital,
      'occupation': m.occupation,
    };
    final data = jsonEncode(dataMap);
    final sig = _sign(schemaVersion.toString(), appSource, data);
    final packet = {
      'v': schemaVersion,
      'src': appSource,
      'data': data,
      'sig': sig,
    };
    return jsonEncode(packet);
  }

  // verify returns Member (photo will be null because it's not in QR)
  static Member? verifyAndDecode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        final int? v =
            map['v'] is int ? map['v'] as int : int.tryParse('${map['v']}');
        final String? src = map['src'] as String?;
        final String? data = map['data'] as String?;
        final String? sig = map['sig'] as String?;
        if (v == schemaVersion &&
            src == appSource &&
            data != null &&
            sig != null) {
          final expected = _sign(v.toString(), src!, data);
          try {
            final expectedBytes = base64Url.decode(expected);
            final sigBytes = base64Url.decode(sig);
            if (expectedBytes.length == sigBytes.length &&
                const ListEquality<int>().equals(expectedBytes, sigBytes)) {
              final memberMap = jsonDecode(data) as Map<String, dynamic>;
              return Member.fromMap(Map<String, dynamic>.from(memberMap));
            }
          } catch (_) {
            return null;
          }
        }
      }
    } catch (_) {}
    return null;
  }
}

/* ------------------------------
   Helpers
   ------------------------------ */
String? _normalizePhotoBase64(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('data:')) {
    final comma = s.indexOf(',');
    if (comma != -1) s = s.substring(comma + 1);
  }
  s = s.replaceAll(RegExp(r'\s+'), '');
  return s.isEmpty ? null : s;
}

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  static const String _listPassword = '1234';

  Future<void> _showListPasswordDialog() async {
    String input = '';
    String? error;
    await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx2, setState2) {
            return AlertDialog(
              title: const Text('Enter password'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    autofocus: true,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      errorText: error,
                    ),
                    onChanged: (v) => input = v,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (input == _listPassword) {
                      Navigator.of(ctx).pop(true);
                    } else {
                      setState2(() => error = 'Wrong password');
                    }
                  },
                  child: const Text('Enter'),
                ),
              ],
            );
          },
        );
      },
    ).then((ok) {
      if (ok == true) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MembersListPage()),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      // Decorative gradient background to make UI more pleasant
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: theme.brightness == Brightness.dark
                ? [Colors.black, Colors.indigo.shade900]
                : [const Color(0xFFEFF6FF), Colors.white],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: Card(
                  elevation: 12,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 28,
                      horizontal: 20,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // AppBar row: dark mode toggle at top-left
                        Row(
                          children: [
                            ValueListenableBuilder<ThemeMode>(
                              valueListenable: themeNotifier,
                              builder: (context, mode, _) {
                                return IconButton(
                                  icon: Icon(
                                    mode == ThemeMode.dark
                                        ? Icons.dark_mode
                                        : Icons.light_mode,
                                  ),
                                  tooltip: mode == ThemeMode.dark
                                      ? 'Switch to light'
                                      : 'Switch to dark',
                                  onPressed: () {
                                    themeNotifier.value =
                                        themeNotifier.value == ThemeMode.dark
                                            ? ThemeMode.light
                                            : ThemeMode.dark;
                                  },
                                );
                              },
                            ),
                            const Spacer(),
                            CircleAvatar(
                              radius: 24,
                              backgroundColor: theme.colorScheme.primary,
                              child: const Icon(
                                Icons.qr_code,
                                size: 28,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'QR Tool',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Manage members, generate and scan signed QR codes',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(220, 52),
                                textStyle: const TextStyle(fontSize: 16),
                              ),
                              icon: const Icon(Icons.qr_code_scanner),
                              label: const Text('Scan'),
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const ScanPage(),
                                ),
                              ),
                            ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(220, 52),
                                textStyle: const TextStyle(fontSize: 16),
                              ),
                              icon: const Icon(Icons.admin_panel_settings),
                              label: const Text('Admin'),
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const AdminLoginPage(),
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.list),
                              label: const Text('List'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(220, 52),
                                side: BorderSide(
                                  color: theme.colorScheme.primary,
                                  width: 1,
                                ),
                              ),
                              onPressed: _showListPasswordDialog,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const SizedBox(height: 6),
                        Text(
                          'you can use dark mode',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* ------------------------------
   Admin Login Page
   ------------------------------ */
class AdminLoginPage extends StatefulWidget {
  const AdminLoginPage({super.key});
  @override
  AdminLoginPageState createState() => AdminLoginPageState();
}

class AdminLoginPageState extends State<AdminLoginPage> {
  final TextEditingController _pw = TextEditingController();
  static const String _adminPassword = '1234';
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  void _tryLogin() {
    if (_pw.text == _adminPassword) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const AddMemberPage()),
      );
    } else {
      setState(() => _error = 'Wrong password');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Admin Login')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _pw,
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: _error,
              ),
              obscureText: true,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _tryLogin, child: const Text('Login')),
          ],
        ),
      ),
    );
  }
}

/* ------------------------------
   Add Member Page (Admin) + updated registration fields
   - auto-generate unique IDs
   - photo capture via camera added
   ------------------------------ */
class AddMemberPage extends StatefulWidget {
  const AddMemberPage({super.key});
  @override
  AddMemberPageState createState() => AddMemberPageState();
}

class AddMemberPageState extends State<AddMemberPage> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController(); // ሙሉእ ስም (word)
  final TextEditingController _id =
      TextEditingController(); // ኣይዲ ቁፅሪ (number+word)
  final TextEditingController _phone =
      TextEditingController(); // ስልኪ ቁፅሪ (number)
  final TextEditingController _age = TextEditingController(); // ዕድመ (number)
  final TextEditingController _gender = TextEditingController(); // ፆታ (word)
  final TextEditingController _nationality =
      TextEditingController(); // ዜግነት (word)
  final TextEditingController _marital = TextEditingController(); // ዋሕስ (word)
  final TextEditingController _occupation =
      TextEditingController(); // ስራሕ (word)

  List<Member> _members = [];
  String? _lastQr;
  String? _photoBase64; // temporary photo for new member

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _members = await MemberStorage.load();
    _members.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    setState(() {});
  }

  Future<void> _saveMembers() async {
    await MemberStorage.save(_members);
  }

  // pick or capture photo
  Future<void> _pickPhoto(ImageSource source) async {
    final picker = ImagePicker();
    try {
      final XFile? xfile = await picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 80,
      );
      if (xfile == null) return;
      final bytes = await xfile.readAsBytes();
      setState(() {
        _photoBase64 = base64Encode(bytes);
      });
    } catch (e) {
      // ignore errors silently
    }
  }

  Widget _photoPreview(double size) {
    if (_photoBase64 == null) {
      return CircleAvatar(
        radius: size / 2,
        child: const Icon(Icons.person, size: 28),
      );
    }
    try {
      final bytes = base64Decode(_photoBase64!);
      return CircleAvatar(
        radius: size / 2,
        backgroundImage: MemoryImage(bytes),
      );
    } catch (_) {
      return CircleAvatar(
        radius: size / 2,
        child: const Icon(Icons.person, size: 28),
      );
    }
  }

  // Validation helpers
  String? _validateWord(String? v, String label) {
    if (v == null || v.trim().isEmpty) return '$label required';
    if (RegExp(r'\d').hasMatch(v)) return '$label must not contain numbers';
    return null;
  }

  String? _validateNumber(String? v, String label) {
    if (v == null || v.trim().isEmpty) return '$label required';
    if (!RegExp(r'^\d+$').hasMatch(v.trim())) {
      return '$label must contain numbers only';
    }
    return null;
  }

  String? _validateIdMixed(String? v, String label) {
    if (v == null || v.trim().isEmpty) return '$label required';
    final s = v.trim();
    if (!RegExp(r'\d').hasMatch(s)) {
      return '$label must contain at least one number';
    }
    if (!RegExp(r'[^\d\s]').hasMatch(s)) {
      return '$label must contain at least one letter/character';
    }
    return null;
  }

  // Auto-generate unique ID
  void _generateId() {
    final base = _name.text.trim().isEmpty
        ? 'member'
        : _name.text.trim().replaceAll(RegExp(r'\s+'), '_').toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final rnd = Random().nextInt(9000) + 1000;
    final gen = 'ID-$base-$now-$rnd';
    _id.text = gen;
    setState(() {});
  }

  Future<void> _addMember() async {
    // If user left id empty, generate one before validating
    if (_id.text.trim().isEmpty) {
      _generateId();
    }

    if (!_formKey.currentState!.validate()) return;
    final mid = _id.text.trim();
    if (mid.isEmpty) return;

    final photo = _normalizePhotoBase64(_photoBase64);
    final newMember = Member(
      id: mid,
      name: _name.text.trim(),
      phone: _phone.text.trim(),
      age: _age.text.trim(),
      gender: _gender.text.trim().isEmpty ? null : _gender.text.trim(),
      nationality:
          _nationality.text.trim().isEmpty ? null : _nationality.text.trim(),
      marital: _marital.text.trim().isEmpty ? null : _marital.text.trim(),
      occupation:
          _occupation.text.trim().isEmpty ? null : _occupation.text.trim(),
      photo: photo,
    );

    final exists = _members.any((m) => m.id == mid);
    if (exists) {
      final idx = _members.indexWhere((m) => m.id == mid);
      _members[idx] = newMember;
    } else {
      _members.add(newMember);
    }

    _members.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    await _saveMembers();

    final member = _members.firstWhere((m) => m.id == mid);
    _lastQr = AppCodec.encodeMember(member);

    _name.clear();
    _id.clear();
    _phone.clear();
    _age.clear();
    _gender.clear();
    _nationality.clear();
    _marital.clear();
    _occupation.clear();
    _photoBase64 = null;

    setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _id.dispose();
    _phone.dispose();
    _age.dispose();
    _gender.dispose();
    _nationality.dispose();
    _marital.dispose();
    _occupation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add Member'),
        actions: [
          IconButton(
            icon: const Icon(Icons.list),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MembersListPage()),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Form(
              key: _formKey,
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () async {
                      final pick = await showModalBottomSheet<ImageSource>(
                        context: context,
                        builder: (ctx) => SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListTile(
                                leading: const Icon(Icons.photo_library),
                                title: const Text('Pick from gallery'),
                                onTap: () =>
                                    Navigator.of(ctx).pop(ImageSource.gallery),
                              ),
                              ListTile(
                                leading: const Icon(Icons.camera_alt),
                                title: const Text('Capture with camera'),
                                onTap: () =>
                                    Navigator.of(ctx).pop(ImageSource.camera),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (pick != null) await _pickPhoto(pick);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: _photoPreview(90),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: () => _pickPhoto(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library),
                        label: const Text('Pick photo'),
                      ),
                      const SizedBox(width: 12),
                      TextButton.icon(
                        onPressed: () => _pickPhoto(ImageSource.camera),
                        icon: const Icon(Icons.camera_alt),
                        label: const Text('Capture photo'),
                      ),
                    ],
                  ),

                  // 1. ሙሉእ ስም (must be word)
                  TextFormField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'ሙሉእ ስም'),
                    validator: (v) => _validateWord(v, 'ሙሉእ ስም'),
                  ),
                  const SizedBox(height: 8),

                  // 2. ኣይዲ ቁፅሪ (number and word) + auto-generate button
                  TextFormField(
                    controller: _id,
                    decoration: InputDecoration(
                      labelText: 'ኣይዲ ቁፅሪ',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.auto_fix_high),
                        tooltip: 'Generate ID',
                        onPressed: _generateId,
                      ),
                    ),
                    validator: (v) => _validateIdMixed(v, 'ኣይዲ ቁፅሪ'),
                  ),
                  const SizedBox(height: 8),

                  // 3. ስልኪ ቁፅሪ (number only)
                  TextFormField(
                    controller: _phone,
                    decoration: const InputDecoration(labelText: 'ስልኪ ቁፅሪ'),
                    keyboardType: TextInputType.number,
                    validator: (v) => _validateNumber(v, 'ስልኪ ቁፅሪ'),
                  ),
                  const SizedBox(height: 8),

                  // 4. ፆታ (word)
                  TextFormField(
                    controller: _gender,
                    decoration: const InputDecoration(labelText: 'ፆታ'),
                    validator: (v) => _validateWord(v, 'ፆታ'),
                  ),
                  const SizedBox(height: 8),

                  // 5. ዕድመ (number only)
                  TextFormField(
                    controller: _age,
                    decoration: const InputDecoration(labelText: 'ዕድመ'),
                    keyboardType: TextInputType.number,
                    validator: (v) => _validateNumber(v, 'ዕድመ'),
                  ),
                  const SizedBox(height: 8),

                  // 6. ዜግነት (word)
                  TextFormField(
                    controller: _nationality,
                    decoration: const InputDecoration(labelText: 'ዜግነት'),
                    validator: (v) => _validateWord(v, 'ዜግነት'),
                  ),
                  const SizedBox(height: 8),

                  // 7. ዋሕስ (word)
                  TextFormField(
                    controller: _marital,
                    decoration: const InputDecoration(labelText: 'ዋሕስ'),
                    validator: (v) => _validateWord(v, 'ዋሕስ'),
                  ),
                  const SizedBox(height: 8),

                  // 8. ስራሕ (word)
                  TextFormField(
                    controller: _occupation,
                    decoration: const InputDecoration(labelText: 'ስራሕ'),
                    validator: (v) => _validateWord(v, 'ስራሕ'),
                  ),
                  const SizedBox(height: 12),

                  ElevatedButton(
                    onPressed: _addMember,
                    child: const Text('Add Member'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            if (_lastQr != null)
              Column(
                children: [
                  const Text('Last generated QR'),
                  const SizedBox(height: 8),
                  Center(
                    child: QrImageView(
                      data: _lastQr!,
                      size: 220,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _lastQr!));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('QR payload copied')),
                      );
                    },
                    child: const Text('Copy QR payload'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/* ------------------------------
   Members List (search/filter + duplicate ID warning + history)
   ------------------------------ */
enum SearchMode { none, name, id, phone }

class MembersListPage extends StatefulWidget {
  const MembersListPage({super.key});
  @override
  MembersListPageState createState() => MembersListPageState();
}

class MembersListPageState extends State<MembersListPage> {
  List<Member> _members = [];
  List<Member> _filtered = [];
  SearchMode _mode = SearchMode.none;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _members = await MemberStorage.load();
    _members.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    _apply(_mode, _query);
  }

  Future<void> _syncFromFirestore() async {
    try {
      final snapshot =
          await FirebaseFirestore.instance.collection('members').get();
      final List<Member> fetched = snapshot.docs.map((doc) {
        final data = doc.data();
        return Member(
          id: data['id'] ?? '',
          name: data['name'] ?? '',
          phone: data['phone'] ?? '',
          photo: data['photo'] ?? '',
          age: '',
        );
      }).toList();

      await MemberStorage.save(fetched);
      await _load();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ Synced with Firestore successfully')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('⚠️ Sync failed: $e')),
        );
      }
    }
  }

  void _apply(SearchMode mode, String q) {
    _mode = mode;
    _query = q.trim();
    if (_query.isEmpty) {
      _filtered = List.from(_members);
    } else {
      final s = _query.toLowerCase();
      if (mode == SearchMode.name) {
        _filtered =
            _members.where((x) => x.name.toLowerCase().contains(s)).toList();
      } else if (mode == SearchMode.id) {
        _filtered =
            _members.where((x) => x.id.toLowerCase().contains(s)).toList();
      } else {
        _filtered =
            _members.where((x) => x.phone.toLowerCase().contains(s)).toList();
      }
    }
    setState(() {});
  }

  Future<void> _showSearch(SearchMode mode) async {
    final ctl = TextEditingController(text: _query);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          mode == SearchMode.name
              ? '🔎 by name'
              : mode == SearchMode.id
                  ? '🔎 by ID'
                  : '🔎 by phone',
        ),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (ok == true) _apply(mode, ctl.text);
  }

  Future<void> _delete(String id) async {
    _members.removeWhere((x) => x.id == id);
    await MemberStorage.save(_members);
    _apply(_mode, _query);
  }

  void _openHistory() => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ScanHistoryPage()),
      ).then((_) => _load());

  Widget _avatar(Member m) {
    final p = _normalizePhotoBase64(m.photo);
    if (p != null) {
      try {
        return CircleAvatar(backgroundImage: MemoryImage(base64Decode(p)));
      } catch (_) {}
    }
    final parts = m.name.trim().split(RegExp(r'\s+'));
    final initials = parts.length == 1
        ? parts[0].substring(0, min(2, parts[0].length)).toUpperCase()
        : (parts[0][0] + parts[1][0]).toUpperCase();
    final colors = [
      Colors.indigo,
      Colors.teal,
      Colors.deepPurple,
      Colors.orange,
      Colors.cyan,
    ];
    final col =
        colors[m.id.codeUnits.fold<int>(0, (p, e) => p + e) % colors.length];
    return CircleAvatar(
      backgroundColor: col,
      child: Text(initials, style: const TextStyle(color: Colors.white)),
    );
  }

  Future<void> _copyPayload(Member m) async {
    final p = AppCodec.encodeMember(m);
    await Clipboard.setData(ClipboardData(text: p));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copied to clipboard')));
  }

  @override
  Widget build(BuildContext context) {
    final list = _filtered;
    final Map<String, int> idCount = {};
    for (var m in _members) {
      final key = m.id.trim();
      idCount[key] = (idCount[key] ?? 0) + 1;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Members'),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync),
            tooltip: 'Sync with Firestore',
            onPressed: _syncFromFirestore,
          ),
          IconButton(icon: const Icon(Icons.history), onPressed: _openHistory),
          IconButton(
            icon: const Icon(Icons.clear),
            onPressed: () => _apply(SearchMode.none, ''),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.search),
                    label: const Text('🔎 by name'),
                    onPressed: () => _showSearch(SearchMode.name),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.perm_identity),
                    label: const Text('🔍 by ID'),
                    onPressed: () => _showSearch(SearchMode.id),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.phone),
                    label: const Text('🔍 by phone'),
                    onPressed: () => _showSearch(SearchMode.phone),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text(
                      'No members',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  )
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (ctx, i) {
                      final m = list[i];
                      final isDup = (idCount[m.id.trim()] ?? 0) > 1;
                      return ListTile(
                        leading: _avatar(m),
                        title: Text(
                          m.name,
                          style: TextStyle(color: isDup ? Colors.red : null),
                        ),
                        subtitle: Text(
                          'ID: ${m.id} • ${m.phone}',
                          style: TextStyle(color: isDup ? Colors.red : null),
                        ),
                        onTap: () async {
                          final updated = await Navigator.push<Member?>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => MemberEditPage(member: m),
                            ),
                          );
                          if (updated != null) {
                            final all = await MemberStorage.load();
                            final newList = all
                                .map((e) => e.id == updated.id ? updated : e)
                                .toList();
                            await MemberStorage.save(newList);
                            await _load();
                          }
                        },
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isDup)
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: Icon(Icons.warning, color: Colors.red),
                              ),
                            IconButton(
                              icon: const Icon(Icons.copy),
                              onPressed: () => _copyPayload(m),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete),
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Delete'),
                                    content: const Text('Delete this member?'),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(false),
                                        child: const Text('No'),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(true),
                                        child: const Text('Yes'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) _delete(m.id);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/* ------------------------------
   Scan History Page
   ------------------------------ */
class ScanHistoryPage extends StatefulWidget {
  const ScanHistoryPage({super.key});
  @override
  State<ScanHistoryPage> createState() => _ScanHistoryPageState();
}

class _ScanHistoryPageState extends State<ScanHistoryPage> {
  List<Map<String, dynamic>> _entries = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _entries = await ScanHistoryStorage.load();
    setState(() {});
  }

  Future<void> _clear() async {
    await ScanHistoryStorage.clear();
    await _load();
  }

  Widget _avatar(Map<String, dynamic> e) {
    final p = _normalizePhotoBase64(e['photo'] as String?);
    if (p != null) {
      try {
        return CircleAvatar(backgroundImage: MemoryImage(base64Decode(p)));
      } catch (_) {}
    }
    final name = (e['name'] ?? '') as String;
    final initials = name.isEmpty
        ? '?'
        : name
            .trim()
            .split(RegExp(r'\s+'))
            .map((p) => p.isEmpty ? '' : p[0])
            .take(2)
            .join()
            .toUpperCase();
    return CircleAvatar(
      backgroundColor: Colors.blueGrey,
      child: Text(initials, style: const TextStyle(color: Colors.white)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan History'),
        actions: [
          IconButton(icon: const Icon(Icons.delete_forever), onPressed: _clear),
        ],
      ),
      body: _entries.isEmpty
          ? Center(
              child: Text(
                'No recent scans',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            )
          : ListView.builder(
              itemCount: _entries.length,
              itemBuilder: (ctx, i) {
                final e = _entries[i];
                final when = e['scannedAt'] as String? ?? '';
                return ListTile(
                  leading: _avatar(e),
                  title: Text(e['name'] ?? ''),
                  subtitle: Text(
                    '${e['id'] ?? ''} • ${e['phone'] ?? ''}\n$when',
                  ),
                  isThreeLine: true,
                  onTap: () {
                    final m = Member.fromMap(Map<String, dynamic>.from(e));
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MemberViewPage(member: m),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

/* ------------------------------
   Scan / View pages (scan saves history)
   ------------------------------ */
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  ScanPageState createState() => ScanPageState();
}

class ScanPageState extends State<ScanPage> {
  final MobileScannerController _controller = MobileScannerController();
  bool _scanned = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _showInvalidDialog(String raw) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('🤔❓'),
        content: const Text('💪Treat him well'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    try {
      await _controller.start();
      _scanned = false;
    } catch (_) {}
  }

  void _handleDetect(BarcodeCapture capture) async {
    if (_scanned) return;
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final raw = barcodes.first.rawValue ?? '';
    if (raw.isEmpty) return;
    final decoded = AppCodec.verifyAndDecode(raw);
    if (decoded != null) {
      _scanned = true;
      await _controller.stop();
      if (!mounted) return;

      final stored = await MemberStorage.load();
      Member? local = stored.firstWhereOrNull(
        (m) => m.id.trim().toLowerCase() == decoded.id.trim().toLowerCase(),
      );
      local ??= stored.firstWhereOrNull(
        (m) =>
            m.name.trim().toLowerCase() == decoded.name.trim().toLowerCase() &&
            m.phone.trim() == decoded.phone.trim(),
      );
      final show = local ?? decoded;
      // save to history
      await ScanHistoryStorage.add(show);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => MemberViewPage(member: show)),
      );
    } else {
      await _controller.stop();
      await _showInvalidDialog(raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Scaffold(
        appBar: AppBar(title: const Text('Scan QR (Web)')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('QR scanner not available in this web environment.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR')),
      body: Column(
        children: [
          Expanded(
            flex: 5,
            child: MobileScanner(
              controller: _controller,
              onDetect: _handleDetect,
              fit: BoxFit.cover,
            ),
          ),
          Expanded(
            flex: 1,
            child: Center(
              child: Text(
                'Point camera to the QR',
                style: Theme.of(context).textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/* ------------------------------
   Member View (show details + photo)
   ------------------------------ */
class MemberViewPage extends StatelessWidget {
  final Member member;
  const MemberViewPage({super.key, required this.member});

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      return parts[0].substring(0, min(2, parts[0].length)).toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  Widget _photoWidget() {
    final normalized = _normalizePhotoBase64(member.photo);
    if (normalized == null) {
      return CircleAvatar(
        radius: 64,
        backgroundColor: Colors.blueGrey,
        child: Text(
          _initials(member.name),
          style: const TextStyle(fontSize: 28, color: Colors.white),
        ),
      );
    }
    try {
      final bytes = base64Decode(normalized);
      return CircleAvatar(radius: 64, backgroundImage: MemoryImage(bytes));
    } catch (e) {
      debugPrint('Member photo decode failed: $e');
      return CircleAvatar(
        radius: 64,
        backgroundColor: Colors.blueGrey,
        child: Text(
          _initials(member.name),
          style: const TextStyle(fontSize: 28, color: Colors.white),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final payload = AppCodec.encodeMember(member);
    return Scaffold(
      appBar: AppBar(title: const Text('Member Details')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.person),
              title: const Text('Full Name'),
              subtitle: Text(member.name),
            ),
            ListTile(
              leading: const Icon(Icons.badge),
              title: const Text('ID'),
              subtitle: Text(member.id),
            ),
            ListTile(
              leading: const Icon(Icons.phone),
              title: const Text('Phone'),
              subtitle: Text(member.phone),
            ),
            ListTile(
              leading: const Icon(Icons.cake),
              title: const Text('Age'),
              subtitle: Text(member.age),
            ),
            if ((member.gender ?? '').isNotEmpty)
              ListTile(
                leading: const Icon(Icons.wc),
                title: const Text('ፆታ'),
                subtitle: Text(member.gender!),
              ),
            if ((member.nationality ?? '').isNotEmpty)
              ListTile(
                leading: const Icon(Icons.flag),
                title: const Text('ዜግነት'),
                subtitle: Text(member.nationality!),
              ),
            if ((member.marital ?? '').isNotEmpty)
              ListTile(
                leading: const Icon(Icons.favorite),
                title: const Text('ዋሕስ'),
                subtitle: Text(member.marital!),
              ),
            if ((member.occupation ?? '').isNotEmpty)
              ListTile(
                leading: const Icon(Icons.work),
                title: const Text('ስራሕ'),
                subtitle: Text(member.occupation!),
              ),
            const SizedBox(height: 12),
            Center(child: _photoWidget()),
            const SizedBox(height: 16),
            const Text('Member QR', textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Center(child: QrImageView(data: payload, size: 220)),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const WelcomePage()),
              ),
              child: const Text('Back to Home'),
            ),
          ],
        ),
      ),
    );
  }
}

/* ------------------------------
   Member Edit Page (camera capture added)
   ------------------------------ */
class MemberEditPage extends StatefulWidget {
  final Member member;
  const MemberEditPage({super.key, required this.member});
  @override
  MemberEditPageState createState() => MemberEditPageState();
}

class MemberEditPageState extends State<MemberEditPage> {
  late TextEditingController _name;
  late TextEditingController _id;
  late TextEditingController _phone;
  late TextEditingController _age;
  late TextEditingController _gender;
  late TextEditingController _nationality;
  late TextEditingController _marital;
  late TextEditingController _occupation;
  String? _qrPayload;
  String? _photoBase64;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.member.name);
    _id = TextEditingController(text: widget.member.id);
    _phone = TextEditingController(text: widget.member.phone);
    _age = TextEditingController(text: widget.member.age);
    _gender = TextEditingController(text: widget.member.gender ?? '');
    _nationality = TextEditingController(text: widget.member.nationality ?? '');
    _marital = TextEditingController(text: widget.member.marital ?? '');
    _occupation = TextEditingController(text: widget.member.occupation ?? '');
    _qrPayload = AppCodec.encodeMember(widget.member);
    _photoBase64 = _normalizePhotoBase64(widget.member.photo);
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final picker = ImagePicker();
    try {
      final XFile? xfile = await picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 80,
      );
      if (xfile == null) return;
      final bytes = await xfile.readAsBytes();
      setState(() {
        _photoBase64 = base64Encode(bytes);
      });
    } catch (_) {}
  }

  Widget _photoPreview(double size) {
    if (_photoBase64 == null) {
      return CircleAvatar(
        radius: size / 2,
        child: const Icon(Icons.person, size: 28),
      );
    }
    try {
      final bytes = base64Decode(_photoBase64!);
      return CircleAvatar(
        radius: size / 2,
        backgroundImage: MemoryImage(bytes),
      );
    } catch (_) {
      return CircleAvatar(
        radius: size / 2,
        child: const Icon(Icons.person, size: 28),
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _id.dispose();
    _phone.dispose();
    _age.dispose();
    _gender.dispose();
    _nationality.dispose();
    _marital.dispose();
    _occupation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final updated = Member(
      id: _id.text.trim(),
      name: _name.text.trim(),
      phone: _phone.text.trim(),
      age: _age.text.trim(),
      gender: _gender.text.trim().isEmpty ? null : _gender.text.trim(),
      nationality:
          _nationality.text.trim().isEmpty ? null : _nationality.text.trim(),
      marital: _marital.text.trim().isEmpty ? null : _marital.text.trim(),
      occupation:
          _occupation.text.trim().isEmpty ? null : _occupation.text.trim(),
      photo: _normalizePhotoBase64(_photoBase64),
    );

    final all = await MemberStorage.load();
    final exists = all.any((m) => m.id == updated.id);
    if (exists) {
      final idx = all.indexWhere((m) => m.id == updated.id);
      all[idx] = updated;
    } else {
      all.add(updated);
    }
    all.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await MemberStorage.save(all);
    setState(() {
      _qrPayload = AppCodec.encodeMember(updated);
    });
    Navigator.of(context).pop(updated);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Member')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Align(
              alignment: Alignment.center,
              child: GestureDetector(
                onTap: () async {
                  final pick = await showModalBottomSheet<ImageSource>(
                    context: context,
                    builder: (ctx) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            leading: const Icon(Icons.photo_library),
                            title: const Text('Pick from gallery'),
                            onTap: () =>
                                Navigator.of(ctx).pop(ImageSource.gallery),
                          ),
                          ListTile(
                            leading: const Icon(Icons.camera_alt),
                            title: const Text('Capture with camera'),
                            onTap: () =>
                                Navigator.of(ctx).pop(ImageSource.camera),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (pick != null) await _pickPhoto(pick);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: _photoPreview(90),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Pick from gallery'),
                ),
                const SizedBox(width: 12),
                TextButton.icon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Capture with camera'),
                ),
              ],
            ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'ሙሉእ ስም'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _id,
              decoration: const InputDecoration(labelText: 'ኣይዲ ቁፅሪ'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phone,
              decoration: const InputDecoration(labelText: 'ስልኪ ቁፅሪ'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _gender,
              decoration: const InputDecoration(labelText: 'ፆታ'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _age,
              decoration: const InputDecoration(labelText: 'ዕድመ'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nationality,
              decoration: const InputDecoration(labelText: 'ዜግነት'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _marital,
              decoration: const InputDecoration(labelText: 'ዋሕስ'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _occupation,
              decoration: const InputDecoration(labelText: 'ስራሕ'),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _save,
              child: const Text('Save & Generate QR'),
            ),
            const SizedBox(height: 12),
            if (_qrPayload != null)
              Column(
                children: [
                  const Text('Member QR'),
                  const SizedBox(height: 8),
                  Center(child: QrImageView(data: _qrPayload!, size: 220)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

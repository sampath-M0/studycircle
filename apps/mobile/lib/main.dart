import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  runApp(const MaterialApp(home: SmokeTest()));
}

class SmokeTest extends StatefulWidget {
  const SmokeTest({super.key});
  @override
  State<SmokeTest> createState() => _SmokeTestState();
}

class _SmokeTestState extends State<SmokeTest> {
  String result = 'Press the button';

  Future<void> run() async {
    final sb = Supabase.instance.client;
    try {
      final email = 'test${DateTime.now().millisecondsSinceEpoch}@example.com';
      await sb.auth.signUp(email: email, password: 'Test12345!');
      await sb.rpc('create_group',
          params: {'p_name': 'Test group', 'p_education_level': 'engineering'});
      final groups = await sb.from('study_groups').select();
      setState(() => result = 'Groups visible: ${groups.length}');
    } catch (e) {
      setState(() => result = 'Error: $e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(result),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: run, child: const Text('Run smoke test')),
          ]),
        ),
      );
}
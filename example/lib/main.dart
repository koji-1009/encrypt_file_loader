import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const MyHomePage(title: 'Flutter Demo Home Page'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  final _client = http.Client();
  late final _loader = EncryptFileLoader(source: HttpFileSource(_client));
  // aes_cbc.json holds its bytes as a JSON array.
  late final _bodyTextLoader = EncryptFileLoader(
    source: HttpFileSource(_client, responseType: ResponseType.bodyText),
  );
  String _result = 'no loaded data';

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Future<void> _close() async {
    await _loader.close();
    await _bodyTextLoader.close();
    _client.close();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_result),
            ElevatedButton(
              onPressed: () async {
                final value = await _loader.loadAndDecrypt(
                  key: 'https://raw.githubusercontent.com/koji-1009/encrypt_file_loader/main/fixture/plain.json',
                  type: const TypePlain(),
                );

                setState(() {
                  _result = switch (value) {
                    LoaderSuccess(data: final data) => utf8.decode(data),
                    _ => 'no loaded data',
                  };
                });
              },
              child: const Text('load plain text'),
            ),
            ElevatedButton(
              onPressed: () async {
                final key = await AesCbcSecretKey.importRawKey([
                  169,
                  153,
                  153,
                  89,
                  151,
                  174,
                  104,
                  213,
                  193,
                  185,
                  118,
                  112,
                  123,
                  39,
                  157,
                  141,
                ]);
                final iv = Uint8List.fromList([
                  205,
                  108,
                  3,
                  111,
                  125,
                  147,
                  153,
                  175,
                  228,
                  101,
                  195,
                  225,
                  18,
                  252,
                  192,
                  222,
                ]);

                final value = await _bodyTextLoader.loadAndDecrypt(
                  key: 'https://raw.githubusercontent.com/koji-1009/encrypt_file_loader/main/fixture/aes_cbc.json',
                  type: TypeAesCbc(key: key, iv: iv),
                );

                setState(() {
                  _result = switch (value) {
                    LoaderSuccess(data: final data) => utf8.decode(data),
                    _ => 'no loaded data',
                  };
                });
              },
              child: const Text('load aes cbc'),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import '../../domain/models/profissional_model.dart';
import '../local/local_storage_service.dart';

class AuthService {
  final FirebaseAuth? _authInjetado;
  final FirebaseFirestore? _firestoreInjetado;
  final LocalStorageService _localStorage;

  AuthService({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    LocalStorageService? localStorage,
  })  : _authInjetado = auth,
        _firestoreInjetado = firestore,
        _localStorage = localStorage ?? LocalStorageService();

  FirebaseAuth? get _auth {
    if (_authInjetado != null) return _authInjetado;
    if (Firebase.apps.isEmpty) return null;
    return FirebaseAuth.instance;
  }

  FirebaseFirestore? get _firestore {
    if (_firestoreInjetado != null) return _firestoreInjetado;
    if (Firebase.apps.isEmpty) return null;
    return FirebaseFirestore.instance;
  }

  User? get usuarioAtual => _auth?.currentUser;

  Stream<User?> get authStateChanges {
    final auth = _auth;
    if (auth == null) return const Stream<User?>.empty();
    return auth.authStateChanges();
  }

  String _normalizarEmail(String email) => email.trim().toLowerCase();

  ProfissionalModel _reconstruirComUid(
    ProfissionalModel base,
    String uid,
  ) {
    return ProfissionalModel(
      uid: uid,
      nome: base.nome,
      email: base.email,
      ubs: base.ubs,
      perfilAcesso: base.perfilAcesso,
      aceitouPrivacidade: base.aceitouPrivacidade,
    );
  }

  Future<ProfissionalModel?> obterProfissionalSalvo() {
    return _localStorage.obterProfissional();
  }

  bool _isErroDeRede(Object error) {
    if (error is TimeoutException) return true;
    if (error is FirebaseAuthException &&
        error.code == 'network-request-failed') {
      return true;
    }
    if (error is FirebaseException && error.code == 'unavailable') {
      return true;
    }
    final texto = error.toString().toLowerCase();
    return texto.contains('network') ||
        texto.contains('socket') ||
        texto.contains('unavailable') ||
        texto.contains('timed out') ||
        texto.contains('failed host lookup');
  }

  Future<ProfissionalModel?> login({
    required String email,
    required String senha,
  }) async {
    final emailLimpo = email.trim();

    if (emailLimpo.isEmpty || senha.isEmpty) {
      throw FirebaseAuthException(
        code: 'missing-credentials',
        message: 'Informe e-mail e senha.',
      );
    }

    final auth = _auth;
    if (auth == null) {
      throw StateError('Firebase Auth não inicializado.');
    }

    try {
      final credencial = await auth
          .signInWithEmailAndPassword(
            email: emailLimpo,
            password: senha,
          )
          .timeout(const Duration(seconds: 12));

      final user = credencial.user;
      if (user == null) return null;

      final salvoLocal = await _localStorage.obterProfissional();
      final mesmoPerfilLocal = salvoLocal != null &&
          (salvoLocal.uid == user.uid ||
              _normalizarEmail(salvoLocal.email) ==
                  _normalizarEmail(user.email ?? emailLimpo));

      ProfissionalModel profissional;
      try {
        final db = _firestore;
        final doc = db != null
            ? await db
                .collection('profissionais')
                .doc(user.uid)
                .get()
                .timeout(const Duration(seconds: 8))
            : null;

        if (doc != null && doc.exists && doc.data() != null) {
          profissional = ProfissionalModel.fromMap({
            ...doc.data()!,
            'uid': user.uid,
            'email': user.email ?? doc.data()!['email'] ?? emailLimpo,
          });
        } else if (mesmoPerfilLocal) {
          profissional = _reconstruirComUid(salvoLocal, user.uid);
          if (db != null) {
            await db
                .collection('profissionais')
                .doc(user.uid)
                .set(profissional.toMap(), SetOptions(merge: true));
          }
        } else {
          profissional = ProfissionalModel(
            uid: user.uid,
            nome: user.displayName ?? '',
            email: user.email ?? emailLimpo,
            ubs: '',
            perfilAcesso: 'ACS',
            aceitouPrivacidade: false,
          );
        }
      } catch (_) {
        profissional = mesmoPerfilLocal
            ? _reconstruirComUid(salvoLocal, user.uid)
            : ProfissionalModel(
                uid: user.uid,
                nome: user.displayName ?? '',
                email: user.email ?? emailLimpo,
                ubs: '',
                perfilAcesso: 'ACS',
                aceitouPrivacidade: false,
              );
      }

      await _localStorage.salvarProfissional(profissional);
      await _localStorage.salvarCredencialOffline(
        email: emailLimpo,
        senha: senha,
      );
      return profissional;
    } catch (e) {
      if (_isErroDeRede(e)) {
        final senhaValidaOffline = await _localStorage.validarCredencialOffline(
          email: emailLimpo,
          senha: senha,
        );
        if (!senhaValidaOffline) {
          throw FirebaseAuthException(
            code: 'offline-auth-failed',
            message:
                'Sem internet: informe a senha válida da conta salva neste aparelho.',
          );
        }

        final salvoLocal = await _localStorage.obterProfissional();
        if (salvoLocal != null &&
            _normalizarEmail(salvoLocal.email) ==
                _normalizarEmail(emailLimpo)) {
          return salvoLocal;
        }
      }
      rethrow;
    }
  }

  Future<ProfissionalModel?> cadastrar({
    required String nome,
    required String email,
    required String senha,
    required String ubs,
    required String perfilAcesso,
    required bool aceitouPrivacidade,
  }) async {
    final emailLimpo = email.trim();
    final auth = _auth;
    if (auth == null) {
      throw StateError('Firebase Auth não inicializado.');
    }

    final credencial = await auth.createUserWithEmailAndPassword(
      email: emailLimpo,
      password: senha,
    );

    final user = credencial.user;
    if (user == null) return null;

    await user.updateDisplayName(nome.trim());

    final profissional = ProfissionalModel(
      uid: user.uid,
      nome: nome.trim(),
      email: user.email ?? emailLimpo,
      ubs: ubs.trim(),
      perfilAcesso: perfilAcesso,
      aceitouPrivacidade: aceitouPrivacidade,
    );

    final db = _firestore;
    if (db != null) {
      await db
          .collection('profissionais')
          .doc(user.uid)
          .set(profissional.toMap(), SetOptions(merge: true));
    }

    await _localStorage.salvarProfissional(profissional);
    await _localStorage.salvarCredencialOffline(
      email: emailLimpo,
      senha: senha,
    );
    return profissional;
  }

  Future<void> logout() async {
    final auth = _auth;
    if (auth == null) return;
    try {
      await auth.signOut().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Permite encerrar a sessão ativa mesmo sem rede
    }
  }
}
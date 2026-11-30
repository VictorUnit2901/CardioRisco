import 'package:shared_preferences/shared_preferences.dart';
import '../data/local/local_storage_service.dart';
import '../domain/models/avaliacao_model.dart';
import '../domain/models/enums_avaliacao.dart';
import '../domain/services/calculadora_framingham.dart';

/// Só para testar no modo debug: cria o paciente P-9001 com três avaliações
/// (há 90, 45 e 1 dia), com os fatores de risco melhorando. Serve para ver a
/// comparação e o gráfico de evolução sem esperar avaliações reais.
///
/// As avaliações entram como "sincronizadas" para NÃO serem enviadas ao
/// Firestore. Chamar de novo só repõe as mesmas três (os ids são fixos).
Future<void> gerarPacienteDeTeste() async {
  const codigo = 'P-9001';
  const calculadora = CalculadoraFramingham();
  final armazenamento = LocalStorageService();
  final profissional = await armazenamento.obterProfissional();
  final uid = profissional?.uid ?? 'teste';
  final agora = DateTime.now();

  AvaliacaoModel montar(
    int numero,
    int diasAtras, {
    required bool fumante,
    required int pressao,
    required bool remedio,
    required int colesterol,
    required int hdl,
  }) {
    final data = agora.subtract(Duration(days: diasAtras));
    final base = AvaliacaoModel(
      id: 'teste-$codigo-$numero',
      codigoPaciente: codigo,
      profissionalId: uid,
      dataHora: data,
      etapaAtual: 2,
      idade: 55,
      sexo: Sexo.masculino,
      fumante: fumante,
      diabetico: false,
      pressaoSistolica: pressao,
      usaRemedioPressao: remedio,
      colesterolTotal: colesterol,
      hdl: hdl,
      statusSync: StatusSincronizacao.sincronizado,
      atualizadoEm: data,
    );
    return base.copyWith(resultado: calculadora.calcular(base));
  }

  final novas = [
    montar(1, 90,
        fumante: true, pressao: 155, remedio: false, colesterol: 245, hdl: 36),
    montar(2, 45,
        fumante: false, pressao: 140, remedio: true, colesterol: 220, hdl: 42),
    montar(3, 1,
        fumante: false, pressao: 126, remedio: true, colesterol: 192, hdl: 50),
  ];

  // Junta com o que já existe, trocando só as avaliações de teste.
  final atuais = await armazenamento.obterAvaliacoesLocais();
  final ids = novas.map((a) => a.id).toSet();
  final todas = [...atuais.where((a) => !ids.contains(a.id)), ...novas];

  final prefs = await SharedPreferences.getInstance();
  // Mesma chave que o LocalStorageService usa para a lista de avaliações.
  await prefs.setStringList(
    'cardiorisco_avaliacoes_locais',
    todas.map((a) => a.toJson()).toList(),
  );
}

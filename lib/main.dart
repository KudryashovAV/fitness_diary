import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ==========================================
// 📁 lib/models/exercise_model.dart
// Модель описания упражнения из исходного списка
// ==========================================
class ExerciseInfo {
  final String name;
  final bool isBase;
  final String group;

  ExerciseInfo({required this.name, required this.isBase, required this.group});

  /// Метод для создания объекта из Map (полезно для JSON)
  factory ExerciseInfo.fromMap(Map<String, dynamic> map) {
    return ExerciseInfo(
      name: map['название'],
      isBase: map['базовое'],
      group: map['группа'],
    );
  }
}

// ==========================================
// 📁 lib/models/workout_data.dart
// Модели для хранения результатов тренировок
// ==========================================

/// Описывает один конкретный подход
class ExerciseSet {
  int reps;
  double weight;
  bool isWarmup;

  ExerciseSet({required this.reps, this.weight = 0, this.isWarmup = false});

  Map<String, dynamic> toJson() => {
    'reps': reps,
    'weight': weight,
    'isWarmup': isWarmup,
  };
  factory ExerciseSet.fromJson(Map<String, dynamic> json) => ExerciseSet(
    reps: json['reps'],
    weight: json['weight'],
    isWarmup: json['isWarmup'],
  );
}

/// Описывает упражнение в рамках текущей тренировки
class WorkoutExercise {
  final ExerciseInfo info;
  final List<ExerciseSet> sets;
  final String intensityType; // силовая, многоповторка, выносливость
  bool isCompleted;

  WorkoutExercise({
    required this.info,
    required this.sets,
    required this.intensityType,
    this.isCompleted = false,
  });

  /// Рассчитывает суммарный поднятый вес в упражнении (только где введен вес > 0)
  double get totalVolume =>
      sets.fold(0, (sum, set) => sum + (set.reps * set.weight));

  /// Считает количество подходов, где указан вес
  int get completedSetsCount => sets.where((s) => s.weight > 0).length;

  Map<String, dynamic> toJson() => {
    'infoName': info.name,
    'sets': sets.map((s) => s.toJson()).toList(),
    'intensity': intensityType,
    'isCompleted': isCompleted,
  };
  factory WorkoutExercise.fromJson(Map<String, dynamic> json) {
    return WorkoutExercise(
      // Ищем инфо в библиотеке по сохраненному имени
      info: exerciseLibrary.firstWhere((e) => e.name == json['infoName']),
      sets: (json['sets'] as List).map((s) => ExerciseSet.fromJson(s)).toList(),
      intensityType: json['intensity'],
      isCompleted: json['isCompleted'] ?? false,
    );
  }
}

/// Описывает завершенную тренировочную сессию
class WorkoutSession {
  final DateTime date;
  final List<WorkoutExercise> exercises;

  WorkoutSession({required this.date, required this.exercises});

  double get totalVolume =>
      exercises.fold(0, (sum, ex) => sum + ex.totalVolume);
  int get totalSets =>
      exercises.fold(0, (sum, ex) => sum + ex.completedSetsCount);

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'exercises': exercises.map((e) => e.toJson()).toList(),
  };

  factory WorkoutSession.fromJson(Map<String, dynamic> json) => WorkoutSession(
    date: DateTime.parse(json['date']),
    exercises: (json['exercises'] as List)
        .map((e) => WorkoutExercise.fromJson(e))
        .toList(),
  );
}

// ==========================================
// 📁 lib/logic/storage_service.dart
// Сервис локального хранилища
// ==========================================

class StorageService {
  static const String _historyKey = 'workout_history';
  static const String _currentWorkoutKey =
      'current_workout_draft'; // Новый ключ
  static const String _lastDateKey = 'last_generated_date';

  /// Сохраняет весь список истории в память телефона
  Future<void> saveHistory(List<WorkoutSession> history) async {
    final prefs = await SharedPreferences.getInstance();
    // Превращаем список объектов в JSON-строку
    String rawJson = jsonEncode(history.map((s) => s.toJson()).toList());
    await prefs.setString(_historyKey, rawJson);
  }

  /// Загружает историю из памяти
  Future<List<WorkoutSession>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    String? rawJson = prefs.getString(_historyKey);

    if (rawJson == null || rawJson.isEmpty) return [];

    try {
      List<dynamic> decoded = jsonDecode(rawJson);
      return decoded.map((item) => WorkoutSession.fromJson(item)).toList();
    } catch (e) {
      print("Ошибка при загрузке истории: $e");
      return [];
    }
  }

  Future<void> saveCurrentWorkout(
    List<WorkoutExercise> workout,
    DateTime? date,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    String rawJson = jsonEncode(workout.map((e) => e.toJson()).toList());
    await prefs.setString(_currentWorkoutKey, rawJson);
    if (date != null) {
      await prefs.setString(_lastDateKey, date.toIso8601String());
    }
  }

  Future<Map<String, dynamic>> loadDraft() async {
    final prefs = await SharedPreferences.getInstance();
    String? workoutJson = prefs.getString(_currentWorkoutKey);
    String? dateStr = prefs.getString(_lastDateKey);

    return {
      'workout': workoutJson, // вернем строку, распарсим в провайдере
      'date': dateStr != null ? DateTime.parse(dateStr) : null,
    };
  }
}

// ==========================================
// 📁 lib/logic/workout_generator.dart
// Класс-генератор логики Full-Body тренировки
// ==========================================
class WorkoutGenerator {
  /// Генерирует тренировку на день на основе правил групп и истории
  static List<WorkoutExercise> generate(
    List<ExerciseInfo> library,
    List<WorkoutSession> history,
    List<String> focusGroups, // Список выбранных групп
  ) {
    if (focusGroups.isEmpty) return [];

    var lastTwoWorkoutsEx = history
        .take(2)
        .expand((s) => s.exercises.map((e) => e.info.name))
        .toSet();

    var available = library
        .where((e) => !lastTwoWorkoutsEx.contains(e.name))
        .toList();

    List<WorkoutExercise> workout = [];

    // 1. Берем только выбранные группы в порядке их выбора
    List<String> groupsOrder = focusGroups.map((g) => g.toLowerCase()).toList();

    // Запоминаем первую группу для добавления в конец
    String firstGroup = groupsOrder.first;

    // 2. Итерируемся ТОЛЬКО по выбранным группам
    for (var groupName in groupsOrder) {
      _addPairForGroup(workout, groupName, available, library);
    }

    // 3. Добавляем дополнительную пару для ПЕРВОЙ группы в самый конец
    // Используем ту же логику добавления пары
    _addPairForGroup(workout, firstGroup, available, library);

    return workout;
  }

  /// Вспомогательный метод для добавления пары упражнений по группе
  static void _addPairForGroup(
    List<WorkoutExercise> workout,
    String groupName,
    List<ExerciseInfo> available,
    List<ExerciseInfo> library,
  ) {
    var groupEx = available.where((e) => e.group == groupName).toList();

    if (groupEx.length < 2) {
      groupEx = library.where((e) => e.group == groupName).toList()..shuffle();
    } else {
      groupEx.shuffle();
    }

    if (groupEx.isEmpty) return;

    ExerciseInfo ex1 = groupEx.firstWhere(
      (e) => e.isBase,
      orElse: () => groupEx[0],
    );

    ExerciseInfo ex2 = groupEx.firstWhere(
      (e) => e.name != ex1.name,
      orElse: () => groupEx.length > 1 ? groupEx[1] : groupEx[0],
    );

    // Чтобы упражнения в доп. паре не дублировали те, что уже в списке (по возможности)
    // проверяем, нет ли уже ex1 или ex2 в текущем workout
    if (workout.any((we) => we.info.name == ex1.name) && groupEx.length > 2) {
      ex1 = groupEx.firstWhere(
        (e) => !workout.any((we) => we.info.name == e.name),
        orElse: () => ex1,
      );
    }

    workout.add(_createExercise(ex1, isFirstInPair: true));
    workout.add(
      _createExercise(ex2, isFirstInPair: false, prevEx: workout.last),
    );
  }

  static WorkoutExercise _createExercise(
    ExerciseInfo info, {
    required bool isFirstInPair,
    WorkoutExercise? prevEx,
  }) {
    int workingSets = 3;
    int reps = 10;
    String type = "многоповторная";

    if (isFirstInPair && info.isBase) {
      workingSets = Random().nextInt(3) + 3; // 3, 4 или 5
      if (workingSets == 3) {
        reps = [16, 20][Random().nextInt(2)];
        type = "выносливость";
      } else if (workingSets == 4) {
        reps = [10, 12][Random().nextInt(2)];
        type = "многоповторка";
      } else {
        reps = [6, 8][Random().nextInt(2)];
        type = "силовая";
      }
    } else {
      workingSets = 3;
      // Логика зависимости от предыдущего упражнения
      int prevReps = prevEx?.sets.last.reps ?? 10;
      if (prevReps <= 8) {
        reps = [16, 20][Random().nextInt(2)];
        type = "выносливость";
      } else if (prevReps <= 12) {
        reps = [16, 20][Random().nextInt(2)];
        type = "многоповторка";
      } else {
        reps = [6, 8][Random().nextInt(2)];
        type = "силовая";
      }
    }

    List<ExerciseSet> sets = [];
    if (isFirstInPair && info.isBase) {
      sets.addAll([
        ExerciseSet(reps: reps, isWarmup: true),
        ExerciseSet(reps: reps, isWarmup: true),
      ]);
    }
    sets.addAll(List.generate(workingSets, (_) => ExerciseSet(reps: reps)));

    return WorkoutExercise(info: info, sets: sets, intensityType: type);
  }
}

// ==========================================
// 📁 lib/logic/app_state.dart
// Главный провайдер состояния приложения
// ==========================================
class AppProvider extends ChangeNotifier {
  final StorageService _storage = StorageService();
  List<WorkoutSession> _history = [];
  List<WorkoutExercise> _currentWorkout = [];
  List<String> _lastFocusGroups = [];
  List<String> _currentFocusGroups = [];
  DateTime? _lastGeneratedDate;
  bool _isDark = false;
  ThemeMode _themeMode = ThemeMode.system;

  // Геттер для общего количества тренировок
  int get totalWorkouts => _history.length;

  // Геттер для тренировок за текущий месяц
  int get monthlyWorkouts {
    final now = DateTime.now();
    return _history
        .where(
          (session) =>
              session.date.month == now.month && session.date.year == now.year,
        )
        .length;
  }

  // Геттер для тренировок за текущий год
  int get yearlyWorkouts {
    final now = DateTime.now();
    return _history.where((session) => session.date.year == now.year).length;
  }

  AppProvider() {
    _init();
  }

  Future<void> _init() async {
    _history = await _storage.loadHistory();

    // Загружаем черновик
    final draft = await _storage.loadDraft();
    if (draft['workout'] != null) {
      List<dynamic> decoded = jsonDecode(draft['workout']);
      _currentWorkout = decoded
          .map((item) => WorkoutExercise.fromJson(item))
          .toList();
      _lastGeneratedDate = draft['date'];
    }

    notifyListeners();
    print(
      '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!История загружена: ${_history.length}',
    );
  }

  // Расчет тренировок за последние 7 дней для графика
  Map<String, int> get lastWeekActivity {
    Map<String, int> activity = {
      'Пн': 0,
      'Вт': 0,
      'Ср': 0,
      'Чт': 0,
      'Пт': 0,
      'Сб': 0,
      'Вс': 0,
    };

    final now = DateTime.now();
    final weekAgo = now.subtract(const Duration(days: 7));

    final days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

    for (var session in _history) {
      if (session.date.isAfter(weekAgo)) {
        // weekday в Dart: 1 (Пн) - 7 (Вс)
        String dayName = days[session.date.weekday - 1];
        activity[dayName] = (activity[dayName] ?? 0) + 1;
      }
    }
    return activity;
  }

  /// Умный метод входа в тренировку
  void startWorkoutLogic(List<String> groups) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // ПРОВЕРКА: Если тренировка уже есть И она создана СЕГОДНЯ
    if (_currentWorkout.isNotEmpty && _lastGeneratedDate != null) {
      final lastDate = DateTime(
        _lastGeneratedDate!.year,
        _lastGeneratedDate!.month,
        _lastGeneratedDate!.day,
      );
      if (lastDate == today) {
        return; // Просто выходим, ничего не перегенерируем
      }
    }

    // Если список пуст или наступил новый день — генерируем заново
    forceRegenerate(groups);
  }

  /// Принудительная генерация (для кнопки "Обновить")
  void forceRegenerate(List<String> groups) {
    startWorkoutWithFocus(groups);
  }

  Future<void> _saveDraftToDisk() async {
    await _storage.saveCurrentWorkout(_currentWorkout, _lastGeneratedDate);
  }

  List<WorkoutSession> get history => _history;
  List<WorkoutExercise> get currentWorkout => _currentWorkout;
  ThemeMode get themeMode => _themeMode;

  /// Проверка: была ли тренировка вчера
  bool wasTrainingYesterday() {
    if (_history.isEmpty) return false;
    final lastDate = _history.last.date;
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    return lastDate.year == yesterday.year &&
        lastDate.month == yesterday.month &&
        lastDate.day == yesterday.day;
  }

  /// Переключение темы
  void setTheme(ThemeMode mode) {
    _themeMode = mode;
    notifyListeners();
  }

  /// Метод ищет вес последнего подхода для аналогичного упражнения и типа нагрузки
  /// [exerciseName] - название упражнения
  /// [intensity] - тип нагрузки (силовая и т.д.)
  double? getLastWeight(String exerciseName, String intensity) {
    for (var session in _history.reversed) {
      for (var ex in session.exercises) {
        if (ex.info.name == exerciseName && ex.intensityType == intensity) {
          // Берем вес последнего рабочего подхода
          return ex.sets.lastWhere((s) => !s.isWarmup && s.weight > 0).weight;
        }
      }
    }
    return null;
  }

  /// Метод обновляет данные упражнения и помечает его как выполненное
  /// [exercise] - объект упражнения с заполненными весами
  void saveExerciseProgress(WorkoutExercise exercise) {
    exercise.isCompleted = exercise.sets.any((s) => s.weight > 0);
    _saveDraftToDisk(); // Сохраняем каждое изменение веса
    notifyListeners();
    // Здесь должен быть вызов метода сохранения всей тренировки в SharedPreferences
  }

  /// Генерация новой тренировки
  void startNewWorkout() {
    // Если группы не выбраны, можно оставить пустым или вызвать диалог
    _currentWorkout = WorkoutGenerator.generate(
      exerciseLibrary,
      _history,
      _currentFocusGroups,
    );
    notifyListeners();
  }

  /// Сохранение тренировки
  void finishWorkout() async {
    if (currentWorkout.isNotEmpty) {
      final newSession = WorkoutSession(
        date: DateTime.now(),
        exercises: List.from(currentWorkout),
      );

      _history.add(newSession);
      _saveToDisk(); // Асинхронное сохранение

      currentWorkout.clear();
      _currentWorkout.clear();
      _lastGeneratedDate = null; // Очищаем дату
      _saveDraftToDisk();
      notifyListeners();
    }
  }

  Future<void> _saveToDisk() async {
    await _storage.saveHistory(_history);
  }

  void startWorkoutWithFocus(List<String> groups) {
    _currentFocusGroups = groups; // Запоминаем выбор для возможных обновлений
    _currentWorkout = WorkoutGenerator.generate(
      exerciseLibrary,
      _history,
      groups,
    );
    _lastGeneratedDate = DateTime.now();
    _saveDraftToDisk();
    notifyListeners();
  }

  /// Метод для кнопки обновления в AppBar
  void refreshCurrentWorkout() {
    // Перегенерируем строго по тем же группам
    if (_currentFocusGroups.isNotEmpty) {
      _currentWorkout = WorkoutGenerator.generate(
        exerciseLibrary,
        _history,
        _currentFocusGroups,
      );
      _saveDraftToDisk();
      notifyListeners();
    }
  }

  // Обновите метод startWorkoutLogic, чтобы он возвращал bool (нужен ли диалог)
  bool needsNewGeneration() {
    if (_currentWorkout.isEmpty) return true;
    if (_lastGeneratedDate == null) return true;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final lastDate = DateTime(
      _lastGeneratedDate!.year,
      _lastGeneratedDate!.month,
      _lastGeneratedDate!.day,
    );

    return lastDate != today;
  }
}

/// Расширение провайдера для финальной статистики
extension WorkoutSummary on AppProvider {
  /// Общее количество подходов, где был введен вес > 0
  int get totalCompletedSets =>
      currentWorkout.fold(0, (sum, ex) => sum + ex.completedSetsCount);

  /// Суммарный поднятый вес (Объем тренировки)
  double get totalWeightLifted =>
      currentWorkout.fold(0, (sum, ex) => sum + ex.totalVolume);

  /// Проверка: не выполнено ни одного упражнения
  bool get isEmptyWorkout => currentWorkout.every((ex) => !ex.isCompleted);

  /// Проверка: выполнено всё идеально (все упражнения и все подходы в них)
  bool get isPerfectWorkout {
    if (isEmptyWorkout) return false;
    return currentWorkout.every((ex) => ex.sets.every((s) => s.weight > 0));
  }
}

extension HistoryStats on AppProvider {
  /// Список всех тренировок из истории (от новых к старым)
  List<WorkoutSession> get history => _history.reversed.toList();

  /// Суммарный вес, поднятый за все время существования приложения
  double get grandTotalWeight => _history.fold(
    0,
    (sum, session) =>
        sum + session.exercises.fold(0, (esum, ex) => esum + ex.totalVolume),
  );

  /// Общее количество выполненных тренировок
  int get totalWorkoutsCount => _history.length;

  /// Средний объем одной тренировки
  double get averageWorkoutVolume =>
      totalWorkoutsCount > 0 ? grandTotalWeight / totalWorkoutsCount : 0;
}

// ==========================================
// 📁 lib/ui/screens/stats_screen.dart
// StatsScreen
// ==========================================

class StatisticsScreen extends StatelessWidget {
  const StatisticsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    final history = state.history.reversed.toList(); // Свежие сверху

    return CustomScrollView(
      slivers: [
        // Блок с общей статистикой
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                _buildStatCard("Всего", "${state.totalWorkouts}", Colors.blue),
                const SizedBox(width: 12),
                _buildStatCard(
                  "Этот месяц",
                  "${state.monthlyWorkouts}",
                  Colors.green,
                ),
                const SizedBox(width: 12),
                _buildStatCard(
                  "Рекорд",
                  "${state.yearlyWorkouts}",
                  Colors.orange,
                ),
              ],
            ),
          ),
        ),

        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              "История тренировок",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ),

        // Список прошлых тренировок
        history.isEmpty
            ? const SliverToBoxAdapter(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(40.0),
                    child: Text("История пока пуста"),
                  ),
                ),
              )
            : SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final session = history[index];
                  return Card(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: ExpansionTile(
                      title: Text(
                        "Тренировка ${session.date.day}.${session.date.month}.${session.date.year}",
                      ),
                      subtitle: Text("Упражнений: ${session.exercises.length}"),
                      leading: const Icon(
                        Icons.fitness_center,
                        color: Colors.blue,
                      ),
                      children: session.exercises
                          .map(
                            (ex) => ListTile(
                              dense: true,
                              title: Text(ex.info.name),
                              subtitle: Text("${ex.sets.length} подходов"),
                              trailing: Text(ex.intensityType),
                            ),
                          )
                          .toList(),
                    ),
                  );
                }, childCount: history.length),
              ),
      ],
    );
  }

  Widget _buildStatCard(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}

class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    final history = state.history;

    return Scaffold(
      appBar: AppBar(title: const Text("Мой Прогресс"), centerTitle: true),
      body: history.isEmpty
          ? _buildEmptyState()
          : Column(
              children: [
                _buildOverallDashboard(state),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      "История тренировок",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: history.length,
                    itemBuilder: (context, index) {
                      final session = history[index];
                      return _WorkoutHistoryCard(session: session);
                    },
                  ),
                ),
              ],
            ),
    );
  }

  /// Состояние, когда тренировок еще не было
  Widget _buildEmptyState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.bar_chart, size: 80, color: Colors.grey),
          SizedBox(height: 16),
          Text(
            "Вы еще не провели ни одной тренировки",
            style: TextStyle(color: Colors.grey, fontSize: 16),
          ),
        ],
      ),
    );
  }

  /// Дашборд с общими цифрами (Верхняя часть экрана)
  Widget _buildOverallDashboard(AppProvider state) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.blueAccent.withOpacity(0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.blueAccent.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildStatItem("Тренировок", "${state.totalWorkoutsCount}"),
          _buildStatItem(
            "Всего тонн",
            (state.grandTotalWeight / 1000).toStringAsFixed(1),
          ),
          _buildStatItem(
            "Среднее (кг)",
            state.averageWorkoutVolume.toStringAsFixed(0),
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.blueAccent,
          ),
        ),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
      ],
    );
  }
}

/// Карточка конкретной тренировки в списке истории
class _WorkoutHistoryCard extends StatelessWidget {
  final WorkoutSession session;
  const _WorkoutHistoryCard({required this.session});

  @override
  Widget build(BuildContext context) {
    // Считаем объем этой конкретной тренировки
    final double volume = session.exercises.fold(
      0,
      (sum, ex) => sum + ex.totalVolume,
    );
    final String dateStr =
        "${session.date.day}.${session.date.month}.${session.date.year}";

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: ListTile(
        leading: const CircleAvatar(
          backgroundColor: Colors.blueAccent,
          child: Icon(Icons.fitness_center, color: Colors.white, size: 20),
        ),
        title: Text(
          dateStr,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text("Упражнений: ${session.exercises.length}"),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              "${volume.toStringAsFixed(0)} кг",
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: Colors.green,
              ),
            ),
            const Text(
              "общий вес",
              style: TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/screens/summary_screen.dart
// Экран статистики
// ==========================================

/// Экран итогов тренировки.
/// Отображает разные сообщения и кнопки в зависимости от полноты выполнения упражнений.
class SummaryScreen extends StatelessWidget {
  const SummaryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    final n = state.totalCompletedSets;
    final x = state.totalWeightLifted.toStringAsFixed(1);

    // Определяем сценарий
    if (state.isEmptyWorkout) {
      return _buildEmptyState(context);
    } else if (state.isPerfectWorkout) {
      return _buildPerfectState(context, n, x);
    } else {
      return _buildPartialState(context, n, x);
    }
  }

  // --- СЦЕНАРИЙ 1: НИЧЕГО НЕ СДЕЛАНО ---
  Widget _buildEmptyState(BuildContext context) {
    return Scaffold(
      appBar: _buildAppBar(context, "Итоги"),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              "Кажется вы по ошибке попали сюда",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20),
            ),
            const SizedBox(height: 40),
            _buildBrightButton(
              context,
              "Вернуться на экран тренировки",
              () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }

  // --- СЦЕНАРИЙ 2: ЧАСТИЧНОЕ ВЫПОЛНЕНИЕ ---
  Widget _buildPartialState(BuildContext context, int n, String x) {
    return Scaffold(
      appBar: _buildAppBar(context, "Результат"),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              "Круто! Вы сделали $n подходов и подняли $x килограмм",
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18),
            ),
            const SizedBox(height: 12),
            const Text(
              "Но мы с вами знаем, что вы можете ещё!",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 40),
            _buildBrightButton(
              context,
              "Вернуться на экран тренировки",
              () => Navigator.pop(context),
            ),
            const SizedBox(height: 16),
            _buildSecondaryButton(context, "На главную", () {
              context
                  .read<AppProvider>()
                  .finishWorkout(); // Сохраняем и выходим
              Navigator.of(context).popUntil((route) => route.isFirst);
            }),
          ],
        ),
      ),
    );
  }

  // --- СЦЕНАРИЙ 3: ИДЕАЛЬНАЯ ТРЕНИРОВКА ---
  Widget _buildPerfectState(BuildContext context, int n, String x) {
    return Scaffold(
      appBar: _buildAppBar(context, "Триумф!"),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              "Круто! Вы сделали $n подходов и подняли $x килограмм",
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18),
            ),
            const SizedBox(height: 12),
            const Text(
              "Это была отличная тренировка! Отдохните и возвращайтесь в зал снова. Постоянство путь к успеху!",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 40),
            _buildBrightButton(context, "Вернуться на главный экран", () {
              context.read<AppProvider>().finishWorkout();
              Navigator.of(context).popUntil((route) => route.isFirst);
            }),
            const SizedBox(height: 16),
            _buildSecondaryButton(
              context,
              "Экран тренировки",
              () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }

  // --- ВСПОМОГАТЕЛЬНЫЕ ВИДЖЕТЫ (Гайды доступности и ТЗ) ---

  /// Кастомный AppBar согласно ТЗ (название по центру, кнопка назад слева)
  PreferredSizeWidget _buildAppBar(BuildContext context, String title) {
    return AppBar(
      centerTitle: true,
      title: Text(title),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.pop(context),
      ),
    );
  }

  /// Яркая кнопка на всю ширину
  Widget _buildBrightButton(
    BuildContext context,
    String text,
    VoidCallback onPressed,
  ) {
    return SizedBox(
      width: double.infinity,
      height: 60,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Theme.of(context).colorScheme.onPrimary,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: onPressed,
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  /// Кнопка в треть экрана, с тенью, в цвет фона, с серым текстом
  Widget _buildSecondaryButton(
    BuildContext context,
    String text,
    VoidCallback onPressed,
  ) {
    return Center(
      child: SizedBox(
        width: MediaQuery.of(context).size.width / 3,
        height: 50,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 6,
                offset: const Offset(0, 3),
              ),
            ],
            border: Border.all(color: Colors.grey.withOpacity(0.5)),
          ),
          child: InkWell(
            onTap: onPressed,
            child: Center(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/screens/exercise_screen.dart
// Экран упражнения
// ==========================================

/// Экран записи результатов конкретного упражнения.
/// Здесь вводятся веса для каждого подхода и отображаются советы.
class ExerciseScreen extends StatefulWidget {
  final int exerciseIndex; // Индекс упражнения в текущей тренировке

  const ExerciseScreen({super.key, required this.exerciseIndex});

  @override
  State<ExerciseScreen> createState() => _ExerciseScreenState();
}

class _ExerciseScreenState extends State<ExerciseScreen> {
  late List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppProvider>();
    final exercise = state.currentWorkout[widget.exerciseIndex];

    // Создаем контроллеры для каждого инпута веса
    _controllers = exercise.sets
        .map(
          (s) => TextEditingController(
            text: s.weight > 0 ? s.weight.toString() : "",
          ),
        )
        .toList();
  }

  @override
  void dispose() {
    for (var c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  /// Возвращает текст совета в зависимости от типа нагрузки
  String _getAdvice(String type) {
    switch (type) {
      case "силовая":
        return "Распределите вес в рабочих повторах так, чтобы последний подход была работа в отказ";
      case "многоповторная":
        return "Возьмите 60% от своего максимального веса.";
      case "выносливость":
        return "Возьмите 50% от своего максимального веса. Последний подход должен быть до отказа";
      default:
        return "";
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    final exercise = state.currentWorkout[widget.exerciseIndex];
    final lastWeight = state.getLastWeight(
      exercise.info.name,
      exercise.intensityType,
    );

    // Цвет для AppBar и фона (согласно контрастности)
    final Color themeColor = exercise.intensityType == "силовая"
        ? Colors.red
        : exercise.intensityType == "многоповторная"
        ? Colors.green
        : Colors.orange;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: themeColor,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(exercise.info.name),
        centerTitle: true,
      ),
      body: Column(
        children: [
          // Блок информации о нагрузке
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: themeColor.withOpacity(0.1),
            child: Column(
              children: [
                Text(
                  exercise.intensityType.toUpperCase(),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: themeColor,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _getAdvice(exercise.intensityType),
                  textAlign: TextAlign.center,
                ),
                if (lastWeight != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    "Прошлый вес: $lastWeight кг",
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ],
            ),
          ),

          // Заголовки таблицы
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 1,
                  child: Text(
                    "Сет",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Expanded(
                  flex: 1,
                  child: Text(
                    "Повт",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    "Вес (кг)",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    "Итого",
                    style: TextStyle(fontWeight: FontWeight.bold),
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: ListView.builder(
              itemCount: exercise.sets.length,
              itemBuilder: (context, index) {
                final set = exercise.sets[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 1,
                        child: Text(
                          "${index + 1}${set.isWarmup ? ' (Р)' : ''}",
                        ),
                      ),
                      Expanded(flex: 1, child: Text("${set.reps}")),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _controllers[index],
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (val) {
                            setState(() {
                              set.weight = double.tryParse(val) ?? 0;
                            });
                          },
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          "${(set.reps * set.weight).toStringAsFixed(1)} кг",
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          // Подвал с суммой и кнопкой
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Colors.grey.shade300)),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      "Суммарный вес:",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      "${exercise.totalVolume.toStringAsFixed(1)} кг",
                      style: const TextStyle(fontSize: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 55),
                    backgroundColor: themeColor,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () {
                    state.saveExerciseProgress(exercise);
                    Navigator.pop(context);
                  },
                  child: const Text(
                    "СОХРАНИТЬ",
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/theme.dart
// Настройки контрастной темы (Accessibility)
// ==========================================
class AppTheme {
  static ThemeData get light => ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: Brightness.light,
      // Обеспечиваем высокий контраст для текста
      onSurface: Colors.black,
    ),
  );

  static ThemeData get dark => ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: Brightness.dark,
      onSurface: Colors.white,
    ),
  );
}
// ==========================================
// 📁 lib/ui/screens/yesterday_warning_screen.dart
// Экран-предупреждение
// ==========================================

/// Экран, который появляется, если пользователь тренировался вчера.
/// Содержит предупреждение и выбор: продолжить или вернуться.
class YesterdayWarningScreen extends StatelessWidget {
  const YesterdayWarningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text("Внимание"),
        centerTitle: true,
      ),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              "Тренировка была вчера, я рекомендую отдохнуть сегодня и приступить к новой тренировке завтра",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18),
            ),
            const SizedBox(height: 40),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
              ),
              onPressed: () {
                context.read<AppProvider>().startNewWorkout();
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const WorkoutDayScreen(),
                  ),
                );
              },
              child: const Text("Всё равно начать тренировку"),
            ),
            const SizedBox(height: 16),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text("Вернуться на главный экран"),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/screens/workout_day_screen.dart
// Экран тренировки дня
// ==========================================

/// Экран со списком упражнений на сегодня.
/// Цвета фона элементов меняются в зависимости от типа нагрузки.
class WorkoutDayScreen extends StatelessWidget {
  const WorkoutDayScreen({super.key});

  void _showRefreshConfirmation(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Обновить план?"),
        content: const Text(
          "Текущий прогресс по упражнениям будет сброшен, и сформируется новый список.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("ОТМЕНА"),
          ),
          TextButton(
            onPressed: () {
              context.read<AppProvider>().refreshCurrentWorkout();
              Navigator.pop(context);
            },
            child: const Text("ОБНОВИТЬ", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    final exercises = state.currentWorkout;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text("Тренировка дня"),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _showRefreshConfirmation(context);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: exercises.length,
              itemBuilder: (context, index) {
                final ex = exercises[index];
                return _ExerciseTile(exercise: ex, index: index);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 60),
                backgroundColor: _getFinishButtonColor(exercises),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SummaryScreen(),
                  ),
                );
              },
              child: const Text(
                "Закончить тренировку",
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Определяет цвет кнопки завершения на основе прогресса.
  /// [exercises] - список упражнений текущей тренировки.
  Color _getFinishButtonColor(List<WorkoutExercise> exercises) {
    if (exercises.every((e) => e.isCompleted)) return Colors.green;
    if (exercises.any((e) => e.isCompleted)) return Colors.blue;
    return Colors.red;
  }
}

class _ExerciseTile extends StatelessWidget {
  final WorkoutExercise exercise;
  final int index;
  const _ExerciseTile({required this.exercise, required this.index});

  @override
  Widget build(BuildContext context) {
    // Выбор цвета согласно вашим правилам
    Color bgColor;
    if (exercise.intensityType == "силовая")
      bgColor = Colors.red.withOpacity(0.8);
    else if (exercise.intensityType == "многоповторная")
      bgColor = Colors.green.withOpacity(0.8);
    else
      bgColor = Colors.yellow.withOpacity(0.8);

    // Цвет текста для контраста (Accessibility)
    Color textColor = bgColor.computeLuminance() > 0.5
        ? Colors.black
        : Colors.white;

    return Card(
      color: bgColor,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListTile(
        title: Text(
          "${exercise.info.name}, ${exercise.intensityType}",
          style: TextStyle(color: textColor, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          "Подходов: ${exercise.sets.length}",
          style: TextStyle(color: textColor.withOpacity(0.8)),
        ),
        trailing: exercise.isCompleted
            ? const Icon(Icons.check_circle, color: Colors.white)
            : null,
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ExerciseScreen(exerciseIndex: index),
            ),
          );
        },
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/main_screen.dart
// Главный экран приложения
// ==========================================
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // Индекс текущего выбранного экрана
  int _currentIndex = 0;

  // Метод для показа диалога (перенесен сюда)
  void _showFocusGroupDialog(BuildContext context) {
    List<String> selectedGroups = [];
    final groups = ['Грудь', 'Спина', 'Плечи', 'Руки', 'Ноги'];

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text("Выберите приоритетные группы"),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: groups.map((group) {
                final isSelected = selectedGroups.contains(group);
                final index = selectedGroups.indexOf(group) + 1;
                return CheckboxListTile(
                  title: Text(group),
                  secondary: isSelected
                      ? CircleAvatar(
                          radius: 12,
                          child: Text(
                            "$index",
                            style: const TextStyle(fontSize: 12),
                          ),
                        )
                      : null,
                  value: isSelected,
                  onChanged: (bool? checked) {
                    setDialogState(() {
                      if (checked == true) {
                        selectedGroups.add(group);
                      } else {
                        selectedGroups.remove(group);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("ОТМЕНА"),
              ),
              ElevatedButton(
                onPressed: selectedGroups.isEmpty
                    ? null
                    : () {
                        context.read<AppProvider>().startWorkoutWithFocus(
                          selectedGroups,
                        );
                        Navigator.pop(context); // Закрыть диалог
                        // Переходим на экран тренировки
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const WorkoutDayScreen(),
                          ),
                        );
                      },
                child: const Text("ПРОДОЛЖИТЬ"),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    int pageIndex = 0;
    if (_currentIndex == 3) pageIndex = 1;
    // В зависимости от индекса показываем либо Главную, либо Статистику
    final List<Widget> pages = [
      _buildHomeContent(context), // Индекс 0
      const StatisticsScreen(), // Индекс 1
    ];

    return Scaffold(
      // IndexedStack сохраняет состояние прокрутки и данных при переключении
      body: IndexedStack(index: pageIndex, children: pages),
      // Передаем функцию обратного вызова в ваш Nav
      bottomNavigationBar: CustomBottomNav(
        currentIndex: _currentIndex,
        onTabSelected: (index) {
          // 2. Используем проверку: меняем состояние только если индекс ДЕЙСТВИТЕЛЬНО другой
          if (_currentIndex != index) {
            setState(() {
              _currentIndex = index;
            });
          }
        },
        onStartPressed: () {
          // Логика кнопки "Старт" (Play)
          _handleStartAction(context);
        },
      ),
    );
  }

  void _handleStartAction(BuildContext context) {
    final state = context.read<AppProvider>();
    if (state.wasTrainingYesterday()) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const YesterdayWarningScreen()),
      );
    } else {
      if (state.needsNewGeneration()) {
        _showFocusGroupDialog(context);
      } else {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const WorkoutDayScreen()),
        );
      }
    }
  }

  // Вынесенный контент главной страницы
  Widget _buildHomeContent(BuildContext context) {
    final state = context.watch<AppProvider>();
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          const Text(
            "Приветствую!",
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
          ),
          Column(
            children: [
              Text("На этой неделе: ${state.history.length} тренировок"),
              Text("В этом месяце: ${state.history.length} тренировок"),
              Text("В этом году: ${state.history.length} тренировок"),
            ],
          ),
          // Старая кнопка в центре (можно оставить или убрать, так как есть Play внизу)
          ElevatedButton(
            onPressed: () => _showFocusGroupDialog(context),
            child: const Text("Настроить план"),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// 📁 lib/ui/widgets/navigation.dart
// Кастомная навигация с большой центральной кнопкой
// ==========================================
class CustomBottomNav extends StatelessWidget {
  final int currentIndex; // Добавляем это поле
  final Function(int) onTabSelected;
  final VoidCallback onStartPressed;

  const CustomBottomNav({
    super.key,
    required this.currentIndex, // Обязательный параметр
    required this.onTabSelected,
    required this.onStartPressed,
  });

  @override
  Widget build(BuildContext context) {
    const activeColor = Colors.blue; // Цвет активной иконки
    const inactiveColor = Colors.grey;

    return BottomAppBar(
      height: 80,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          IconButton(
            icon: Icon(
              Icons.list,
              size: 24,
              // Если currentIndex == 0, красим в синий
              color: currentIndex == 0 ? activeColor : inactiveColor,
            ),
            onPressed: () => onTabSelected(0), // Главная
          ),
          IconButton(
            icon: Icon(
              Icons.settings,
              size: 24,
              color: currentIndex == 1 ? activeColor : inactiveColor,
            ),
            onPressed: () => onTabSelected(1), // Настройки
          ),
          // Кнопка PLAY
          Transform.scale(
            scale: 1.5,
            child: FloatingActionButton(
              elevation: 0,
              onPressed: onStartPressed, // Вызываем логику старта
              child: Icon(Icons.play_arrow, size: 24, color: inactiveColor),
            ),
          ),
          IconButton(
            icon: Icon(
              Icons.person,
              size: 24,
              color: currentIndex == 2 ? activeColor : inactiveColor,
            ),
            onPressed: () => onTabSelected(2), // Профиль
          ),
          IconButton(
            icon: Icon(
              Icons.bar_chart,
              size: 24,
              color: currentIndex == 3 ? activeColor : inactiveColor,
            ),
            onPressed: () => onTabSelected(3), // Статистика
          ),
        ],
      ),
    );
  }
}

// ==========================================
// 📁 lib/data/exercise_library.dart
// Библиотека упражнений
// ==========================================
final List<ExerciseInfo> exerciseLibrary = [
  {
    "название": "жим штанги на скамье горизонтальный",
    "базовое": true,
    "группа": "грудь",
  },
  {
    "название": "жим штанги на скамье под углом",
    "базовое": true,
    "группа": "грудь",
  },
  {
    "название": "жим гантелей на скамье горизонтальный",
    "базовое": true,
    "группа": "грудь",
  },
  {
    "название": "жим гантелей на скамье под углом",
    "базовое": true,
    "группа": "грудь",
  },
  {"название": "хаммер широким хватом", "базовое": false, "группа": "грудь"},
  {"название": "хаммер узким хватом", "базовое": false, "группа": "грудь"},
  {"название": "кроссовер", "базовое": false, "группа": "грудь"},
  {"название": "подтягивания", "базовое": true, "группа": "спина"},
  {"название": "становая тяга", "базовое": true, "группа": "спина"},
  {"название": "тяга Т-штанги", "базовое": true, "группа": "спина"},
  {"название": "тяга блока сверху", "базовое": false, "группа": "спина"},
  {
    "название": "тяга блока горизонтальная",
    "базовое": false,
    "группа": "спина",
  },
  {"название": "тяга гребного тренажера", "базовое": false, "группа": "спина"},
  {"название": "тяга гантели к поясу", "базовое": false, "группа": "спина"},
  {"название": "армейский жим", "базовое": true, "группа": "плечи"},
  {"название": "тяга к подбородку", "базовое": true, "группа": "плечи"},
  {"название": "армейский жим гантелями", "базовое": true, "группа": "плечи"},
  {"название": "отведение рук в стороны", "базовое": false, "группа": "плечи"},
  {"название": "тяга блока к подбородку", "базовое": false, "группа": "плечи"},
  {"название": "махи вперёд", "базовое": false, "группа": "плечи"},
  {"название": "штанга на бицепс", "базовое": true, "группа": "руки"},
  {"название": "молотки", "базовое": true, "группа": "руки"},
  {"название": "бицепс в тренажере", "базовое": true, "группа": "руки"},
  {"название": "разгибание руки назад стоя", "базовое": true, "группа": "руки"},
  {
    "название": "разгибание рук в блоке вниз",
    "базовое": true,
    "группа": "руки",
  },
  {
    "название": "разгибание рук в блоке из-за головы",
    "базовое": true,
    "группа": "руки",
  },
  {"название": "приседания", "базовое": true, "группа": "ноги"},
  {"название": "фронтальные приседания", "базовое": true, "группа": "ноги"},
  {"название": "кубковые приседания", "базовое": true, "группа": "ноги"},
  {"название": "выпады", "базовое": true, "группа": "ноги"},
  {"название": "выпады на месте", "базовое": true, "группа": "ноги"},
  {"название": "мост", "базовое": true, "группа": "ноги"},
  {"название": "наклоны стоя", "базовое": false, "группа": "ноги"},
  {"название": "зашагивание на куб", "базовое": false, "группа": "ноги"},
  {"название": "пистолетик", "базовое": false, "группа": "ноги"},
].map((e) => ExerciseInfo.fromMap(e)).toList();

// ==========================================
// 📁 lib/main.dart
// Точка входа
// ==========================================
void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // РАЗОК РАСКОММЕНТИРУЙТЕ ЭТУ СТРОКУ ДЛЯ ПОЛНОЙ ОЧИСТКИ:
  // final prefs = await SharedPreferences.getInstance();
  // await prefs.clear();

  runApp(
    ChangeNotifierProvider(
      create: (context) => AppProvider(),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppProvider>();
    return MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: state.themeMode,
      home: const MainScreen(),
    );
  }
}

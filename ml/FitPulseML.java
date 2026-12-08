import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Random;
import java.util.function.Supplier;

import weka.classifiers.Classifier;
import weka.classifiers.functions.LinearRegression;
import weka.classifiers.meta.FilteredClassifier;
import weka.classifiers.rules.ZeroR;
import weka.classifiers.trees.J48;
import weka.classifiers.trees.RandomForest;
import weka.core.Attribute;
import weka.core.DenseInstance;
import weka.core.Instance;
import weka.core.Instances;
import weka.core.OptionHandler;
import weka.core.Utils;
import weka.core.Version;
import weka.filters.Filter;
import weka.filters.unsupervised.attribute.InterquartileRange;
import weka.filters.unsupervised.attribute.InterquartileRange.ValueType;
import weka.filters.unsupervised.attribute.ReplaceMissingValues;

class FitPulseML {
    private static final int SEED = 50;
    private static final int FOLDS = 5;
    private static final List<String> LEVELS = List.of("Beginner", "Intermediate", "Advanced");
    private static final List<String> TYPES = List.of("cardio", "hiit", "strength", "yoga", "unknown");
    private static final List<String> FEATURES = List.of("age", "weight_kg", "height_m", "resting_bpm", "workout_type");
    private static final String RULES = "domain-1";
    private static final String IQR = "iqr-1";

    private final Path output;
    private final List<String> models = table("task", "model_version", "algorithm", "options", "selected");
    private final List<String> predictions = table("task", "model_version", "partition", "source_key",
            "actual", "predicted", "residual");
    private final List<String> metrics = table("task", "model_version", "partition", "metric",
            "actual_class", "predicted_class", "value");
    private final List<String> anomalies = table("model_version", "population", "source_key", "date_key",
            "reason", "observed", "lower_bound", "upper_bound");
    private final List<String> partitions = table("task", "source_key", "partition", "cv_fold");
    private final List<String> distributions = table("task", "partition", "class", "count", "min", "max", "mean");

    private FitPulseML(Path output) {
        this.output = output;
    }

    private static List<String> table(String... columns) {
        return new ArrayList<>(List.of(String.join("\t", columns)));
    }

    private static void row(List<String> table, Object... fields) {
        var line = new ArrayList<String>();
        for (Object field : fields) {
            line.add(field == null ? "" : field.toString());
        }
        table.add(String.join("\t", line));
    }

    private void save(String file, List<String> rows) throws Exception {
        Files.writeString(output.resolve(file), String.join("\n", rows) + "\n");
    }

    private static String sha(byte[] data) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
        var hex = new StringBuilder();
        for (byte value : digest) {
            hex.append(String.format(Locale.ROOT, "%02x", value & 0xff));
        }
        return hex.toString();
    }

    private static double number(String value) {
        return value.equals("?") ? Double.NaN : Double.parseDouble(value);
    }

    private static final class Workout {
        final String[] fields;
        final int level;
        boolean test;

        Workout(String[] fields) {
            this.fields = fields;
            level = LEVELS.indexOf(fields[8]);
        }

        double target(boolean classification) {
            return classification ? (level < 0 ? Double.NaN : level) : number(fields[7]);
        }
    }

    private static final class Partition {
        final Instances data;
        final List<String> keys = new ArrayList<>();
        final List<Integer> folds = new ArrayList<>();

        Partition(Instances header) {
            data = new Instances(header, 0);
        }

        void add(Workout workout, int fold, boolean classification) {
            String[] values = workout.fields;
            keys.add(values[1]);
            folds.add(fold);
            data.add(new DenseInstance(1.0, new double[]{number(values[2]), number(values[3]), number(values[4]),
                number(values[5]), TYPES.indexOf(values[6]), workout.target(classification)}));
        }
    }

    private static final class Candidate {
        final String id;
        final Supplier<Classifier> factory;

        Candidate(String id, Supplier<Classifier> factory) {
            this.id = id;
            this.factory = factory;
        }

        Classifier fit(Instances train) throws Exception {
            var pipeline = new FilteredClassifier();
            pipeline.setSeed(SEED);
            pipeline.setFilter(new ReplaceMissingValues());
            pipeline.setClassifier(factory.get());
            pipeline.buildClassifier(train);
            return pipeline;
        }
    }

    private static final class Prediction {
        final String key;
        final double actual;
        final double predicted;

        Prediction(String key, Instance observation, Classifier model) throws Exception {
            this.key = key;
            actual = observation.classValue();
            Instance features = (Instance) observation.copy();
            features.setDataset(observation.dataset());
            features.setClassMissing();
            predicted = model.classifyInstance(features);
            if (!Double.isFinite(predicted)) {
                throw new IllegalStateException("Weka produced a missing or non-finite prediction");
            }
        }
    }

    private static Instances header(String task, boolean classification) {
        var fields = new ArrayList<Attribute>();
        for (String name : FEATURES) {
            fields.add(name.equals("workout_type") ? new Attribute(name, TYPES) : new Attribute(name));
        }
        fields.add(classification ? new Attribute("experience_level", LEVELS) : new Attribute("calories_burned"));
        var data = new Instances(task, fields, 0);
        data.setClassIndex(fields.size() - 1);
        return data;
    }

    private static RandomForest forest() {
        var model = new RandomForest();
        model.setSeed(SEED);
        model.setNumIterations(100);
        model.setNumExecutionSlots(1);
        return model;
    }

    private List<Prediction> crossValidate(Candidate candidate, Partition training) throws Exception {
        var result = new ArrayList<Prediction>();
        for (int fold = 0; fold < FOLDS; fold++) {
            var fit = new Instances(training.data, 0);
            for (int i = 0; i < training.data.size(); i++) {
                if (training.folds.get(i) != fold) {
                    fit.add(training.data.get(i));
                }
            }
            Classifier model = candidate.fit(fit);
            for (int i = 0; i < training.data.size(); i++) {
                if (training.folds.get(i) == fold) {
                    result.add(new Prediction(training.keys.get(i), training.data.get(i), model));
                }
            }
        }
        return result;
    }

    private void distribution(String task, String partition, Instances data) {
        if (data.classAttribute().isNominal()) {
            int[] counts = data.attributeStats(data.classIndex()).nominalCounts;
            for (int i = 0; i < LEVELS.size(); i++) {
                row(distributions, task, partition, LEVELS.get(i), counts[i], null, null, null);
            }
        } else {
            var stats = data.attributeStats(data.classIndex()).numericStats;
            row(distributions, task, partition, null, data.size(),
                data.isEmpty() ? null : stats.min, data.isEmpty() ? null : stats.max, data.isEmpty() ? null : stats.mean);
        }
    }

    private void metric(String task, String model, String partition, String name, double value) {
        row(metrics, task, model, partition, name, null, null, value);
    }

    private double evaluate(String task, Candidate model, String partition, List<Prediction> results,
                            boolean classification) {
        metric(task, model.id, partition, "n", results.size());
        if (classification) {
            int[][] matrix = new int[LEVELS.size()][LEVELS.size()];
            int correct = 0;
            for (Prediction p : results) {
                int actual = (int) p.actual;
                int predicted = (int) p.predicted;
                matrix[actual][predicted]++;
                correct += actual == predicted ? 1 : 0;
                row(predictions, task, model.id, partition, p.key, LEVELS.get(actual), LEVELS.get(predicted), null);
            }
            double accuracy = (double) correct / results.size();
            metric(task, model.id, partition, "accuracy", accuracy);
            double f1Sum = 0;
            int supportedClasses = 0;
            for (int i = 0; i < LEVELS.size(); i++) {
                int support = 0;
                int assigned = 0;
                for (int j = 0; j < LEVELS.size(); j++) {
                    support += matrix[i][j];
                    assigned += matrix[j][i];
                    row(metrics, task, model.id, partition, "confusion", LEVELS.get(i), LEVELS.get(j), matrix[i][j]);
                }
                int hits = matrix[i][i];
                row(metrics, task, model.id, partition, "support", LEVELS.get(i), null, support);
                if (assigned > 0) {
                    row(metrics, task, model.id, partition, "precision", LEVELS.get(i), null, (double) hits / assigned);
                }
                if (support > 0) {
                    double f1 = 2.0 * hits / (support + assigned);
                    row(metrics, task, model.id, partition, "recall", LEVELS.get(i), null, (double) hits / support);
                    row(metrics, task, model.id, partition, "f1", LEVELS.get(i), null, f1);
                    f1Sum += f1;
                    supportedClasses++;
                }
            }
            double macroF1 = f1Sum / supportedClasses;
            metric(task, model.id, partition, "macro_f1", macroF1);
            return -macroF1;
        }

        double abs = 0;
        double squared = 0;
        double total = 0;
        double cross = 0;
        double predictedTotal = 0;
        double actualMean = results.stream().mapToDouble(p -> p.actual).average().orElseThrow();
        double predictedMean = results.stream().mapToDouble(p -> p.predicted).average().orElseThrow();
        for (Prediction p : results) {
            double residual = p.actual - p.predicted;
            double actualDelta = p.actual - actualMean;
            double predictedDelta = p.predicted - predictedMean;
            abs += Math.abs(residual);
            squared += residual * residual;
            total += actualDelta * actualDelta;
            cross += actualDelta * predictedDelta;
            predictedTotal += predictedDelta * predictedDelta;
            row(predictions, task, model.id, partition, p.key, p.actual, p.predicted, residual);
        }
        double rmse = Math.sqrt(squared / results.size());
        metric(task, model.id, partition, "rmse", rmse);
        metric(task, model.id, partition, "mae", abs / results.size());
        metric(task, model.id, partition, "mean_residual", results.stream()
                .mapToDouble(p -> p.actual - p.predicted).average().orElseThrow());
        if (total > 0) {
            metric(task, model.id, partition, "r_squared", 1 - squared / total);
        }
        if (total > 0 && predictedTotal > 0) {
            metric(task, model.id, partition, "correlation", cross / Math.sqrt(total * predictedTotal));
        }
        return rmse;
    }

    private void supervised(List<Workout> workouts, boolean classification) throws Exception {
        String task = classification ? "classification" : "regression";
        var train = new Partition(header(task, classification));
        var test = new Partition(train.data);
        int missing = 0;
        for (Workout workout : workouts) {
            if (Double.isNaN(workout.target(classification))) {
                missing++;
                row(partitions, task, workout.fields[1], "excluded", null);
            } else if (workout.test) {
                test.add(workout, -1, classification);
                row(partitions, task, workout.fields[1], "test", null);
            } else {
                int fold = train.data.size() % FOLDS;
                train.add(workout, fold, classification);
                row(partitions, task, workout.fields[1], "train", fold + 1);
            }
        }
        Files.writeString(output.resolve(task + "-train.arff"), train.data + "\n");
        Files.writeString(output.resolve(task + "-test.arff"), test.data + "\n");
        distribution(task, "train", train.data);
        distribution(task, "test", test.data);
        row(distributions, task, "excluded", null, missing, null, null, null);

        if (train.data.size() < FOLDS || test.data.isEmpty() ||
                (classification && train.data.numDistinctValues(train.data.classIndex()) < 2)) {
            System.err.println("Skipped " + task + ": insufficient labeled train/test observations");
            return;
        }
        var baseline = new Candidate("zero-r-1", ZeroR::new);
        List<Candidate> candidates = classification
                ? List.of(baseline, new Candidate("j48-1", J48::new))
                : List.of(baseline, new Candidate("linear-1", LinearRegression::new),
                          new Candidate("random-forest-1", FitPulseML::forest));
        Candidate selected = baseline;
        double best = Double.POSITIVE_INFINITY;
        for (Candidate candidate : candidates) {
            double score = evaluate(task, candidate, "train_cv", crossValidate(candidate, train), classification);
            if (score < best) {
                best = score;
                selected = candidate;
            }
        }
        for (Candidate candidate : candidates) {
            Classifier spec = candidate.factory.get();
            row(models, task, candidate.id, spec.getClass().getName(), Utils.joinOptions(((OptionHandler) spec).getOptions()),
                candidate == selected);
            if (candidate == baseline || candidate == selected) {
                Classifier model = candidate.fit(train.data);
                var heldOut = new ArrayList<Prediction>();
                for (int i = 0; i < test.data.size(); i++) {
                    heldOut.add(new Prediction(test.keys.get(i), test.data.get(i), model));
                }
                evaluate(task, candidate, "test", heldOut, classification);
                if (candidate == selected && spec instanceof LinearRegression) {
                    Files.writeString(output.resolve("regression-coefficients.txt"), model + "\n");
                }
            }
        }
    }

    private void signal(String[] observation, String version, String reason, double value, Double lower, Double upper) {
        row(anomalies, version, observation[0], observation[1],
            observation[0].equals("workout") ? null : observation[2], reason, value, lower, upper);
    }

    private boolean range(String[] observation, int field, String reason, double min, double max) {
        double value = number(observation[field]);
        if (value < min || value > max) {
            signal(observation, RULES, reason, value, min, max);
            return false;
        }
        return Double.isFinite(value);
    }

    private void iqr(List<String[]> observations, int field) throws Exception {
        if (observations.size() < 8) {
            return;
        }
        var data = new Instances("pulse", new ArrayList<>(List.of(new Attribute("avg_bpm"))), observations.size());
        for (String[] observation : observations) {
            data.add(new DenseInstance(1.0, new double[]{number(observation[field])}));
        }
        var filter = new InterquartileRange();
        filter.setAttributeIndices("1");
        filter.setOutlierFactor(1.5);
        filter.setExtremeValuesFactor(3.0);
        filter.setExtremeValuesAsOutliers(true);
        filter.setInputFormat(data);
        Instances flags = Filter.useFilter(data, filter);
        if (filter.getValues(ValueType.IQR)[0] <= 0) {
            return;
        }
        double lower = filter.getValues(ValueType.LOWER_OUTLIER_VALUES)[0];
        double upper = filter.getValues(ValueType.UPPER_OUTLIER_VALUES)[0];
        for (int i = 0; i < flags.size(); i++) {
            if (flags.get(i).value(1) == 1) {
                signal(observations.get(i), IQR, "AVG_BPM_IQR", data.get(i).value(0), lower, upper);
            }
        }
    }

    private void detect(List<String[]> observations) throws Exception {
        row(models, "anomaly", RULES, "domain", "see docs/ml.md", false);
        row(models, "anomaly", IQR, InterquartileRange.class.getName(),
                "avg_bpm per population; min_n=8; outlier=1.5; extreme=3; include_extreme=true", false);
        var workoutPulse = new ArrayList<String[]>();
        var fitbitPulse = new ArrayList<String[]>();
        for (String[] observation : observations) {
            if (observation[0].equals("workout")) {
                range(observation, 5, "RESTING_BPM_OUT_OF_RANGE", 25, 150);
                boolean max = range(observation, 9, "MAX_BPM_OUT_OF_RANGE", 30, 230);
                boolean avg = range(observation, 10, "AVG_BPM_OUT_OF_RANGE", 30, 220);
                if (max && avg && number(observation[10]) > number(observation[9])) {
                    signal(observation, RULES, "AVERAGE_ABOVE_PEAK", number(observation[10]), null, number(observation[9]));
                } else if (avg && (max || Double.isNaN(number(observation[9])))) {
                    workoutPulse.add(observation);
                }
                double duration = number(observation[11]);
                if (duration <= 0) {
                    signal(observation, RULES, "NONPOSITIVE_DURATION", duration, 0.0, null);
                } else if (duration > 240) {
                    signal(observation, RULES, "LONG_WORKOUT", duration, null, 240.0);
                }
            } else if (observation[0].equals("heart_rate")) {
                boolean avg = range(observation, 3, "AVG_BPM_OUT_OF_RANGE", 30, 220);
                boolean min = range(observation, 4, "MIN_BPM_OUT_OF_RANGE", 30, 220);
                boolean max = range(observation, 5, "MAX_BPM_OUT_OF_RANGE", 30, 220);
                double value = number(observation[3]);
                if (avg && min && max) {
                    if (value < number(observation[4]) || value > number(observation[5])) {
                        signal(observation, RULES, "PULSE_SUMMARY_ORDER", value, number(observation[4]), number(observation[5]));
                    } else {
                        fitbitPulse.add(observation);
                    }
                }
            }
        }
        iqr(workoutPulse, 10);
        iqr(fitbitPulse, 3);
    }

    private void run() throws Exception {
        if (!Version.VERSION.equals("3.8.6")) {
            throw new IllegalStateException("Expected Weka 3.8.6, found " + Version.VERSION);
        }
        var source = output.resolve("source.tsv");
        List<String> lines = Files.readAllLines(source);
        if (lines.isEmpty() || !lines.get(0).matches("batch\t[1-9][0-9]*")) {
            throw new IllegalArgumentException("Expected a successfully published warehouse batch");
        }
        var activity = new ArrayList<>(List.of("total_steps,total_distance,very_active_minutes,fairly_active_minutes,"
                + "lightly_active_minutes,sedentary_minutes,calories"));
        var activityKeys = table("source_key", "date_key");
        var observations = new ArrayList<String[]>();
        var workouts = new ArrayList<Workout>();
        for (String line : lines.subList(1, lines.size())) {
            String[] fields = line.split("\t", -1);
            switch (fields[0]) {
                case "workout":
                    workouts.add(new Workout(fields));
                    observations.add(fields);
                    break;
                case "heart_rate":
                    observations.add(fields);
                    break;
                case "activity":
                    row(activityKeys, fields[1], fields[2]);
                    activity.add(String.join(",", List.of(fields).subList(3, fields.length)));
                    break;
                default:
                    throw new IllegalArgumentException("Unknown source population: " + fields[0]);
            }
        }

        // Seeded stratification shares the same holdout assignment across both tasks.
        var shuffled = new ArrayList<Workout>();
        var random = new Random(SEED);
        for (int level = -1; level < LEVELS.size(); level++) {
            var stratum = new ArrayList<Workout>();
            for (Workout workout : workouts) {
                if (workout.level == level) {
                    stratum.add(workout);
                }
            }
            Collections.shuffle(stratum, random);
            int testSize = stratum.size() < 2 ? 0 : Math.max(1, stratum.size() / 5);
            for (int i = 0; i < testSize; i++) {
                stratum.get(i).test = true;
            }
            shuffled.addAll(stratum);
        }
        supervised(shuffled, false);
        supervised(shuffled, true);
        detect(observations);
        save("activity.csv", activity);
        save("activity-keys.tsv", activityKeys);
        save("partitions.tsv", partitions);
        save("distributions.tsv", distributions);
        save("models.tsv", models);
        save("predictions.tsv", predictions);
        save("metrics.tsv", metrics);
        save("anomalies.tsv", anomalies);

        String sourceHash = sha(Files.readAllBytes(source));
        String codeHash = sha(Files.readAllBytes(Path.of(System.getProperty("fitpulse.ml.source"))));
        String runId = sha((sourceHash + codeHash + Version.VERSION).getBytes(StandardCharsets.UTF_8));
        var run = table("model_run_id", "batch_id", "weka_version", "seed", "folds", "source_sha256", "code_sha256",
                "model_count", "prediction_count", "metric_count", "anomaly_count");
        row(run, runId, lines.get(0).split("\t")[1], Version.VERSION, SEED, FOLDS, sourceHash, codeHash,
            models.size() - 1, predictions.size() - 1, metrics.size() - 1, anomalies.size() - 1);
        save("run.tsv", run);
    }

    public static void main(String[] args) throws Exception {
        new FitPulseML(Path.of(args[0])).run();
    }
}

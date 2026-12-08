# Sourced by the producer and J11 so both hash the same ordered set of files.
artifacts=(regression-train.arff regression-test.arff classification-train.arff classification-test.arff
           source.tsv partitions.tsv distributions.tsv activity.csv activity-keys.tsv
           run.tsv models.tsv predictions.tsv metrics.tsv anomalies.tsv)
[[ ! -f regression-coefficients.txt ]] || artifacts+=(regression-coefficients.txt)

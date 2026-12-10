# Run from the package root. An optional argument names a folder for the GEO downloads.
args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) <= 1L)
options(timeout = max(180, getOption("timeout")))
cache <- if (length(args)) args[[1]] else tempdir()
dir.create(cache, recursive = TRUE, showWarnings = FALSE)
out <- file.path("materials", "obesity_age")
stopifnot(dir.exists(out))

geo_file <- function(path) {
  dest <- file.path(cache, basename(path))
  if (file.exists(dest)) return(dest)
  part <- tempfile(tmpdir = cache)
  on.exit(unlink(part))
  status <- download.file(paste0("https://ftp.ncbi.nlm.nih.gov/geo/", path), part, mode = "wb")
  stopifnot(status == 0L, file.rename(part, dest))
  dest
}

# GEO series-matrix headers give one quoted value per sample.
sample_field <- function(lines, field, key = "") {
  row <- lines[startsWith(lines, paste0(field, '\t"', key))]
  stopifnot(length(row) == 1L)
  values <- strsplit(row, "\t", fixed = TRUE)[[1]][-1]
  values <- sub('^"(.*)"$', "\\1", values)
  stopifnot(all(startsWith(values, key)))
  substring(values, nchar(key) + 1L)
}

# Adipose microarrays. Match the complete symbol and Entrez Gene ID.
annotation <- readLines(geo_file("platforms/GPL6nnn/GPL6244/annot/GPL6244.annot.gz"))
header <- annotation[startsWith(annotation, "ID\t")]
stopifnot(length(header) == 1L, startsWith(header, "ID\tGene title\tGene symbol\tGene ID\t"))
probe_row <- grep("^[0-9]+\t[^\t]*\tSLC2A4\t6517\t", annotation, value = TRUE)
stopifnot(length(probe_row) == 1L)
probe <- strsplit(probe_row, "\t", fixed = TRUE)[[1]][1]

arrays <- readLines(geo_file("series/GSE25nnn/GSE25401/matrix/GSE25401_series_matrix.txt.gz"))
ids <- sample_field(arrays, "!Sample_geo_accession")
titles <- sample_field(arrays, "!Sample_title")
age <- as.integer(sample_field(arrays, "!Sample_characteristics_ch1", "age: "))
group <- sub("^WAT_(Obese|Nonobese) \\[[0-9]+\\]$", "\\1", titles)
row <- arrays[startsWith(arrays, paste0(probe, "\t"))]
stopifnot(length(row) == 1L)
table_header <- arrays[match("!series_matrix_table_begin", arrays) + 1L]
signal <- read.delim(text = c(table_header, row), row.names = 1, check.names = FALSE)
stopifnot(setequal(names(signal), ids), !anyDuplicated(ids), !anyDuplicated(titles))
values <- as.numeric(unlist(signal[ids], use.names = FALSE))
stopifnot(all(is.finite(values) & values > 0), sum(group == "Obese") == 30L,
          sum(group == "Nonobese") == 26L, length(group) == 56L)
adipose <- data.frame(sample_id = ids, sample_label = titles, group = group,
                      age_years = age, slc2a4_log2 = log2(values), stringsAsFactors = FALSE)

# Each entry maps one gene symbol to its unique probe on GPL21185.
blood_probes <- c(
  LRRN3 = "A_23_P31376", IFIT1 = "A_23_P52266", ISG15 = "A_23_P819",
  MX1 = "A_23_P17663", OAS1 = "A_23_P64828", CD3D = "A_33_P3375541",
  CD3E = "A_23_P416747", IL7R = "A_23_P404494",
  S100A8 = "A_23_P434809", S100A9 = "A_23_P23048"
)
blood_lines <- readLines(geo_file("series/GSE101nnn/GSE101702/matrix/GSE101702_series_matrix.txt.gz"))
ids <- sample_field(blood_lines, "!Sample_geo_accession")
titles <- sample_field(blood_lines, "!Sample_title")
diagnosis <- sample_field(blood_lines, "!Sample_characteristics_ch1", "diagnosis: ")
age_text <- sample_field(blood_lines, "!Sample_characteristics_ch1", "age: ")
age_text[age_text == "NA"] <- NA_character_
age <- as.integer(age_text)
stopifnot(length(ids) == 159L, !anyDuplicated(ids), !anyDuplicated(titles),
          all(sample_field(blood_lines, "!Sample_platform_id") == "GPL21185"),
          sum(diagnosis == "healthy") == 52L, sum(diagnosis == "influenza") == 107L)

# GEO supplies background-corrected, log2-transformed, quantile-normalised intensities.
# Match columns to sample IDs explicitly and retain the deposited scale.
header <- blood_lines[match("!series_matrix_table_begin", blood_lines) + 1L]
probe_pattern <- paste0('^"(', paste(blood_probes, collapse = "|"), ')"\t')
marker_rows <- grep(probe_pattern, blood_lines, value = TRUE)
stopifnot(length(marker_rows) == length(blood_probes))
signals <- read.delim(text = c(header, marker_rows), row.names = 1, check.names = FALSE)
stopifnot(setequal(rownames(signals), blood_probes), setequal(names(signals), ids))
expression <- t(as.matrix(signals[unname(blood_probes), ids, drop = FALSE]))
colnames(expression) <- names(blood_probes)
stopifnot(is.numeric(expression), all(is.finite(expression)))

# Use the full age range observed in healthy controls for both conditions.
healthy_group <- diagnosis == "healthy"
age_limits <- range(age[healthy_group])
stopifnot(identical(age_limits, c(20L, 75L)))
eligible <- !is.na(age) & age >= age_limits[1] & age <= age_limits[2]
panel <- data.frame(
  sample_id = ids[eligible], sample_label = titles[eligible], age_years = age[eligible],
  age_group = cut(age[eligible], breaks = c(19, 49, 75), labels = c("20-49", "50-75")),
  condition = factor(diagnosis[eligible], levels = c("healthy", "influenza"),
                     labels = c("Healthy", "Influenza")),
  expression[eligible, , drop = FALSE], row.names = NULL, stringsAsFactors = FALSE
)
healthy <- panel[panel$condition == "Healthy", c("sample_id", "sample_label", "age_years", "LRRN3")]
rownames(healthy) <- NULL
stopifnot(!anyNA(panel), all(table(panel$condition, panel$age_group) ==
                               matrix(c(32L, 48L, 20L, 50L), nrow = 2L)))

saveRDS(adipose, file.path(out, "adipose.rds"), version = 2, compress = FALSE)
saveRDS(healthy, file.path(out, "blood_healthy.rds"), version = 2, compress = FALSE)
saveRDS(panel, file.path(out, "blood_panel.rds"), version = 2, compress = FALSE)
message(nrow(adipose), " adipose samples, ", nrow(healthy), " healthy blood samples, and ",
        nrow(panel), " blood samples in the ten-gene panel.")

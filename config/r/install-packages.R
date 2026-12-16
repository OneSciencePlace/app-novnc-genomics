# install-packages.R <list> - install the R packages named in <list>
# (r-packages.txt) into the site library, at image build time. CRAN packages
# come from Posit Package Manager's snapshot of R_CRAN_DATE (ready-built for
# this Ubuntu where there is a build); Bioconductor packages from release
# R_BIOC_VERSION. Fails the build if a package does not install or load.
args <- commandArgs(trailingOnly = TRUE)
lib <- "/usr/local/lib/R/site-library"
lines <- trimws(sub("#.*", "", readLines(args[1])))
lines <- lines[nzchar(lines)]
bioc <- sub("^bioc/", "", lines[startsWith(lines, "bioc/")])
cran <- lines[!startsWith(lines, "bioc/")]

options(
    repos = c(CRAN = sprintf("https://packagemanager.posit.co/cran/__linux__/%s/%s",
                             Sys.getenv("R_DISTRO"), Sys.getenv("R_CRAN_DATE"))),
    BioC_mirror = sprintf("https://packagemanager.posit.co/bioconductor/__linux__/%s/latest",
                          Sys.getenv("R_DISTRO")),
    # Package Manager sends ready-built packages only to a client that says
    # which R and platform it is.
    HTTPUserAgent = sprintf("R/%s R (%s)", getRversion(),
                            paste(getRversion(), R.version$platform, R.version$arch, R.version$os)),
    Ncpus = max(1L, parallel::detectCores()),
    warn = 1
)

install.packages(c(cran, if (length(bioc)) "BiocManager"), lib = lib)
if (length(bioc)) {
    BiocManager::install(version = Sys.getenv("R_BIOC_VERSION"), ask = FALSE, update = FALSE, lib = lib)
    BiocManager::install(bioc, ask = FALSE, update = FALSE, lib = lib)
}

missing <- character()
for (p in c(cran, bioc)) {
    ok <- suppressPackageStartupMessages(requireNamespace(p, lib.loc = lib, quietly = TRUE))
    if (!ok) missing <- c(missing, p)
}
if (length(missing)) stop("not installed: ", paste(missing, collapse = ", "))
ip <- installed.packages(lib.loc = lib)
cat(sprintf("[build] R package %s %s\n", c(cran, bioc), ip[c(cran, bioc), "Version"]), sep = "")

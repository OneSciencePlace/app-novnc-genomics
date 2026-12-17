# Genomics Desktop

## What it is

A Linux desktop in your browser tab with the tools of a genomics course:
searching sequences with BLAST, working with genome intervals and alignments,
running pipelines, and looking at genomes and annotations in IGV.

Nothing is installed on your side. Any modern browser works, and the session
survives you closing the tab: reopen the link and your windows are where you
left them.

## Use cases

- Running a course's lab pipelines with Snakemake, or their Python scripts one
  at a time.
- Searching sequences with NCBI BLAST+, and working with genome files using
  bedtools and samtools.
- Looking at genomes, gene annotations and results in IGV, the Integrative
  Genomics Viewer.
- Cutting out the sequence of a region and searching it with NCBI's web BLAST.
- Trying out Biopython in a terminal, or in a Jupyter notebook.
- Analyzing results in R with RStudio.

## What's included

- A desktop with icons to double-click and a file browser.
- A terminal with Snakemake, Biopython, NCBI BLAST+, bedtools and samtools.
- IGV.
- Firefox, opened on NCBI BLAST (in sessions with a home folder that lasts
  between sessions, on a machine that can reach the internet), and a text
  editor for copying sequences out.
- A course's material, when the session is part of a course: copied into
  your own folder when the session starts.
- JupyterLab (Python and R) and RStudio, when the app turns them on, each in
  a browser tab of its own, with room for packages of your own.

## Where it can run

- **On your own computer**, through Docker.
- **On a research cluster**, through Apptainer/Singularity, as an interactive
  job on a compute node.
- **Through a science gateway**, which starts the session and hands you the
  link.

## Getting started

Start the session and open its link. The terminal opens on your working
folder; if your course has material, it is there, with the course's own
instructions.

Closing the tab leaves the session running, which is intentional. To end it,
choose **End session** in the box at the bottom right, which also shows the
time left, or double-click **Log out** on the desktop.

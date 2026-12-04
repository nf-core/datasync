//
// Subworkflow with functionality specific to the nf-core/datasync pipeline
//

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    IMPORT FUNCTIONS / MODULES / SUBWORKFLOWS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

include { UTILS_NFSCHEMA_PLUGIN     } from '../../nf-core/utils_nfschema_plugin'
include { paramsSummaryMap          } from 'plugin/nf-schema'
include { samplesheetToList         } from 'plugin/nf-schema'
include { paramsHelp                } from 'plugin/nf-schema'
include { completionEmail           } from '../../nf-core/utils_nfcore_pipeline'
include { completionSummary         } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NFCORE_PIPELINE     } from '../../nf-core/utils_nfcore_pipeline'
include { UTILS_NEXTFLOW_PIPELINE   } from '../../nf-core/utils_nextflow_pipeline'

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW TO INITIALISE PIPELINE
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_INITIALISATION {

    take:
    version           // boolean: Display version and exit
    validate_params   // boolean: Boolean whether to validate parameters against the schema at runtime
    monochrome_logs   // boolean: Do not use coloured log outputs
    nextflow_cli_args //   array: List of positional nextflow CLI args
    outdir            //  string: The output directory where the results will be saved
    input             //  string: Path to input samplesheet
    help              // boolean: Display help message and exit
    help_full         // boolean: Show the full help message
    show_hidden       // boolean: Show hidden parameters in the help message

    main:

    ch_versions = channel.empty()

    //
    // Print version and exit if required and dump pipeline parameters to JSON file
    //
    UTILS_NEXTFLOW_PIPELINE (
        version,
        true,
        outdir,
        workflow.profile.tokenize(',').intersect(['conda', 'mamba']).size() >= 1
    )

    //
    // Validate parameters and generate parameter summary to stdout
    //

    def before_text = ""
    def after_text = ""
    before_text = """
-\033[2m----------------------------------------------------\033[0m-
                                        \033[0;32m,--.\033[0;30m/\033[0;32m,-.\033[0m
\033[0;34m        ___     __   __   __   ___     \033[0;32m/,-._.--~\'\033[0m
\033[0;34m  |\\ | |__  __ /  ` /  \\ |__) |__         \033[0;33m}  {\033[0m
\033[0;34m  | \\| |       \\__, \\__/ |  \\ |___     \033[0;32m\\`-._,-`-,\033[0m
                                        \033[0;32m`._,._,\'\033[0m
\033[0;35m  nf-core/datasync ${workflow.manifest.version}\033[0m
-\033[2m----------------------------------------------------\033[0m-
"""
    after_text = """${workflow.manifest.doi ? "\n* The pipeline\n" : ""}${workflow.manifest.doi.tokenize(",").collect { doi -> "    https://doi.org/${doi.trim().replace('https://doi.org/','')}"}.join("\n")}${workflow.manifest.doi ? "\n" : ""}
* The nf-core framework
    https://doi.org/10.1038/s41587-020-0439-x

* Software dependencies
    https://github.com/nf-core/datasync/blob/main/CITATIONS.md
"""
    if (monochrome_logs) {
        before_text = before_text.replaceAll(/\033\[[0-9;]*m/, '')
    }

    command = "nextflow run ${workflow.manifest.name} -profile <docker/singularity/.../institute> --input samplesheet.csv --outdir <OUTDIR>"

    UTILS_NFSCHEMA_PLUGIN (
        workflow,
        validate_params,
        null,
        help,
        help_full,
        show_hidden,
        before_text,
        after_text,
        command,
        null
    )

    //
    // Check config provided to the pipeline
    //
    UTILS_NFCORE_PIPELINE (
        nextflow_cli_args
    )

    //
    // Custom validation for pipeline parameters
    //
    validateInputParameters()

    //
    // Create channel from input file provided through params.input
    //

    channel
        .fromList(samplesheetToList(input, "${projectDir}/assets/schema_input.json"))
        .set { ch_samplesheet }

    emit:
    samplesheet = ch_samplesheet
    versions    = ch_versions
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    SUBWORKFLOW FOR PIPELINE COMPLETION
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/

workflow PIPELINE_COMPLETION {

    take:
    email           //  string: email address
    email_on_fail   //  string: email address sent on pipeline failure
    plaintext_email // boolean: Send plain-text email instead of HTML
    outdir          //    path: Path to output directory where results will be published
    monochrome_logs // boolean: Disable ANSI colour codes in log output
    multiqc_report  //  string: Path to MultiQC report

    main:
    summary_params = paramsSummaryMap(workflow, parameters_schema: "nextflow_schema.json")
    def multiqc_reports = multiqc_report.toList()

    //
    // Completion email and summary
    //
    workflow.onComplete {
        if (email || email_on_fail) {
            completionEmail(
                summary_params,
                email,
                email_on_fail,
                plaintext_email,
                outdir,
                monochrome_logs,
                multiqc_reports.getVal(),
            )
        }

        completionSummary(monochrome_logs)

    }

    workflow.onError {
        log.error "Pipeline failed. Please refer to troubleshooting docs for common issues: https://nf-co.re/docs/running/troubleshooting"
    }
}

/*
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    FUNCTIONS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
*/
//
// Prepare samplesheet channels for rclone operations
//
def prepareSamplesheet(samplesheet) {
    samplesheet.multiMap { meta, input_path, output_path, md5_file, sha_file, md5_value ->
        def normalized_input_path = input_path.toString().replaceFirst('^([a-zA-Z][a-zA-Z0-9+.-]*)://', '$1:')
        def normalized_output_path = output_path.toString().replaceFirst('^([a-zA-Z][a-zA-Z0-9+.-]*)://', '$1:')

        def source = file(input_path)

        def rclone_destination = source.isFile()
            ? normalized_output_path.replaceAll('/+$', '')
            : "${normalized_output_path.replaceAll('/+$', '')}/${source.name}"

        def rclone_check = source.isFile()
            ? normalized_input_path.replaceFirst('/[^/]+$', '')
            : normalized_input_path.replaceAll('/+$', '')

        def sha = sha_file
        def use_md5_val = []

        if (source.isFile() && md5_value) {
            use_md5_val = "${md5_value}  ${source.name}\n"
        } else {
            use_md5_val = false
        }
        def md5 = source.isFile()
            ? md5_value ?: md5_file
            : md5_file

        rclone:   [ meta, normalized_input_path, rclone_destination ]
        checksum: [ meta, md5, sha, rclone_check, use_md5_val ]
    }
}

//
// Check and validate pipeline parameters
//
def validateInputParameters() {

    def samples = samplesheetToList(params.input, "${projectDir}/assets/schema_input.json")

    def requires_download = samples.any { _meta, input_path, _output_path, _md5, sha, _md5_val ->
        sha && (input_path ==~ /^[a-zA-Z][a-zA-Z0-9+.-]*:.*/)
    }

    if (requires_download && params.download) {
        log.warn(
            "The `--download` parameter is enabled. `RCLONE_CHECKSUM` will download remote files. " +
            "Make sure this is what you want, as it may incur substantial cloud costs!"
        )
    }

    if (requires_download && !params.download) {
        log.error(
            "A SHA checksum file was provided for one or more remote files, but `--download` " +
            "is not enabled. `RCLONE_CHECKSUM` cannot verify SHA256 checksums for remote files " +
            "without downloading them. Enable `--download` to proceed."
        )
        exit 1
    }

    samples.any { meta, input_path, _output_path, md5, _sha, md5_val ->

        if (file(input_path).isDirectory() && md5_val) {
            log.error(
                "Invalid samplesheet configuration for sample '${meta.id}': " +
                "md5_val is only compatible with input files, but '${input_path}' is a directory."
            )
            exit 1
        }

        if (file(input_path).isFile() && md5 && md5_val) {
            log.warn(
                "Both md5 and md5_val were provided for sample '${meta.id}'. " +
                "md5_val will be used instead of the md5 input."
            )
        }
    }
}

//
// Create exit code summary
//
def createExitSummary(meta, exit_file, module) {
    def code_map = [
        "0":  "0 - Success",
        "1":  "1 - Error",
        "2":  "2 - Syntax or usage error",
        "3":  "3 - Directory not found",
        "4":  "4 - File not found",
        "5":  "5 - Temporary error",
        "6":  "6 - Less serious error",
        "7":  "7 - Fatal error",
        "8":  "8 - Transfer limit exceeded",
        "9":  "9 - No files transferred",
        "10": "10 - Duration limit exceeded"
    ]
    def exit_code = exit_file.text.trim()
    def code = code_map.get(exit_code, exit_code)

    [meta, "${meta.id}:${module}\t${meta.id}\t${module}\t${code}"]
}
//
// Parse Rclone check and checksum combined.txt file
//
def parseRcloneCheck(meta, check_file) {
    def status_map = [
        '=': 'Match',
        '-': 'Missing in source',
        '+': 'Missing in destination',
        '*': 'Mismatch',
        '!': 'Error'
    ]
    def priority_map = [
        '!': 0,
        '*': 1,
        '-': 2,
        '+': 3,
        '=': 4
    ]

    return check_file.readLines()
        .findAll { line -> line.trim() }
        .collect { line ->
            def fields = line.split(/ /, 2)
            def status = status_map.get(fields[0], fields[0])
            def priority = priority_map.get(fields[0], 0)

            [ meta, "${meta.id}:${fields[1]}\t${status}\t${fields[1]}\t${meta.id}\t${priority}\n" ]
        }
}

//
// Generate methods description for MultiQC
//
def toolCitationText() {
    def citation_text = [
            "Tools used in the workflow included:",
            "Files were transferred to the specified destination using Rclone (Craig-Wood, 2023), which supports data movement across local and cloud storage backends.",
            "File integrity was validated by computing cryptographic checksums with Rclone.",
            "Pipeline results were summarised with MultiQC (Ewels et al. 2016)",
            "."
        ].join(' ').trim()

    return citation_text
}

def toolBibliographyText() {
    def reference_text = [
            "<li>Craig-Wood, N. (2023). Rclone: Rsync for cloud storage (Vers. 1.74.3). Computer software. https://rclone.org</li>",
            "<li>Ewels, P., Magnusson, M., Lundin, S., & Käller, M. (2016). MultiQC: summarize analysis results for multiple tools and samples in a single report. Bioinformatics, 32(19), 3047–3048. doi: /10.1093/bioinformatics/btw354</li>"
        ].join(' ').trim()

    return reference_text
}

def methodsDescriptionText(mqc_methods_yaml) {
    // Convert  to a named map so can be used as with familiar NXF ${workflow} variable syntax in the MultiQC YML file
    def meta = [:]
    meta.workflow = workflow.toMap()
    meta["manifest_map"] = workflow.manifest.toMap()

    // Pipeline DOI
    if (meta.manifest_map.doi) {
        // Using a loop to handle multiple DOIs
        // Removing `https://doi.org/` to handle pipelines using DOIs vs DOI resolvers
        // Removing ` ` since the manifest.doi is a string and not a proper list
        def temp_doi_ref = ""
        def manifest_doi = meta.manifest_map.doi.tokenize(",")
        manifest_doi.each { doi_ref ->
            temp_doi_ref += "(doi: <a href=\'https://doi.org/${doi_ref.replace("https://doi.org/", "").replace(" ", "")}\'>${doi_ref.replace("https://doi.org/", "").replace(" ", "")}</a>), "
        }
        meta["doi_text"] = temp_doi_ref.substring(0, temp_doi_ref.length() - 2)
    } else meta["doi_text"] = ""
    meta["nodoi_text"] = meta.manifest_map.doi ?: ""

    // Tool references
    meta["tool_citations"] = ""
    meta["tool_bibliography"] = ""

    meta["tool_citations"] = toolCitationText().replaceAll(", \\.", ".").replaceAll("\\. \\.", ".").replaceAll(", \\.", ".")
    meta["tool_bibliography"] = toolBibliographyText()


    def methods_text = mqc_methods_yaml.text

    def engine =  new groovy.text.SimpleTemplateEngine()
    def description_html = engine.createTemplate(methods_text).make(meta)

    return description_html.toString()
}

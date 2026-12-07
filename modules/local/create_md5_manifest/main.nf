process CREATE_MD5_MANIFEST {
    tag "$meta.id"

    input:
    tuple val(meta), val(md5_record), val(source_root)

    output:
    tuple val(meta), path('checksum.md5'), val(source_root), emit: manifest

    when:
    task.ext.when == null || task.ext.when

    exec:
    def manifest = task.workDir.resolve('checksum.md5')
    manifest.text = md5_record
}

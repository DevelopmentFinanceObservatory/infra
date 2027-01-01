# Machine-owned: dfo-dcp's deploy workflow opens a PR that changes only the line
# below. CODEOWNERS exempts this file from code-owner review, so a second
# variable here would merge without review. Put other dcp config in
# dfo.auto.tfvars.
datacommons_services_image = "northamerica-northeast1-docker.pkg.dev/dev-fin-observatory/datacommons/dfo-services-image@sha256:333efb78cf87eb42845a219225f59c94a0f9ebad61a02b5be7d490e21f12106a"

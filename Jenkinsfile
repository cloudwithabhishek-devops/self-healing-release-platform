pipeline {
  agent any

  options {
    timestamps()
    buildDiscarder(logRotator(numToKeepStr: '10'))
  }

  environment {
    BUCKET     = 'shrp-artifacts-470339927772'
    AWS_REGION = 'eu-north-1'
  }

  stages {
    stage('Build') {
      steps {
        dir('app') {
          sh 'mvn -B -ntp clean package'
        }
      }
    }

    stage('Upload to S3') {
      steps {
        script {
          def version = sh(
            script: "mvn -q -f app/pom.xml help:evaluate -Dexpression=project.version -DforceStdout",
            returnStdout: true
          ).trim()
          env.RELEASE      = "${version}-build-${env.BUILD_NUMBER}"
          env.ARTIFACT_URI = "s3://${env.BUCKET}/releases/${env.RELEASE}/ROOT.war"
        }
        sh 'aws s3 cp app/target/ROOT.war "$ARTIFACT_URI"'
        echo "Artifact uploaded: ${env.ARTIFACT_URI}"
      }
    }
  }

  post {
    success { archiveArtifacts artifacts: 'app/target/ROOT.war', fingerprint: true }
    failure { echo 'Build failed. Check the stage logs above.' }
  }
}
pipeline {
  agent any

  parameters {
    string(name: 'RELEASE', defaultValue: '', description: 'Release to deploy, e.g. 1.0.1-build-3 (from the shrp-build output)')
    string(name: 'BAKE_SECONDS', defaultValue: '120', description: 'Seconds to watch prod after cutover')
  }

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  environment {
    AWS_REGION = 'eu-north-1'
  }

  stages {
    stage('Validate') {
      steps {
        script {
          if (!params.RELEASE?.trim()) { error 'RELEASE is required, e.g. 1.0.1-build-3' }
          echo "Deploying ${params.RELEASE} to prod (blue/green)"
        }
      }
    }

    stage('Prepare idle color') {
      steps {
        script {
          sh 'bash deploy/bluegreen.sh prepare "$RELEASE"'
          env.PREPARED = 'true'
        }
      }
    }

    stage('Approve cutover') {
      steps {
        timeout(time: 30, unit: 'MINUTES') {
          input message: "Smoke test passed on :8081. Switch users to ${params.RELEASE}?", ok: 'Deploy to prod'
        }
      }
    }

    stage('Cutover') {
      steps { sh 'bash deploy/bluegreen.sh cutover' }
    }

    stage('Bake & verify') {
      environment { BAKE_SECONDS = "${params.BAKE_SECONDS}" }
      steps { sh 'bash deploy/bluegreen.sh verify' }
    }

    stage('Finalize') {
      steps { sh 'bash deploy/bluegreen.sh finalize' }
    }
  }

  post {
    success {
      echo "SUCCESS: ${params.RELEASE} is live in prod."
    }
    unsuccessful {
      script {
        if (env.PREPARED == 'true') {
          echo 'Deploy failed or was aborted. Rolling back...'
          sh 'bash deploy/bluegreen.sh rollback'
        } else {
          echo 'Failed before prepare finished. The script already cleaned up.'
        }
      }
    }
  }
}

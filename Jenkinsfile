pipeline {
  agent {
    label 'rootless-docker'
  }

  options {
    disableConcurrentBuilds()
    skipDefaultCheckout()
    timestamps()
    timeout(time: 15, unit: 'MINUTES')
  }

  triggers {
    cron('H/5 * * * *')
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
      }
    }

    stage('Poll validated releases and deploy') {
      steps {
        withCredentials([
          string(credentialsId: 'meditrack-actions-read', variable: 'GH_TOKEN'),
          usernamePassword(credentialsId: 'meditrack-ghcr-pull', usernameVariable: 'GHCR_USER', passwordVariable: 'GHCR_PULL_TOKEN')
        ]) {
          sh 'bash cd/deploy.sh'
        }
      }
    }
  }
}

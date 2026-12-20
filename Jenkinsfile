pipeline {
    agent any

    options {
        skipDefaultCheckout(true)
        timestamps()
    }

    environment {
        IMAGE_TAG = 'v1.4'
        KUBECONFIG = 'C:\\Users\\omar\\.kube\\config'
        PATH = "C:\\Users\\omar\\AppData\\Local\\Programs\\DockerDesktop\\resources\\bin;C:\\Users\\omar\\AppData\\Local\\Microsoft\\WinGet\\Packages\\Kubernetes.kind_Microsoft.Winget.Source_8wekyb3d8bbwe;${env.PATH}"
    }

    stages {
        stage('Checkout SCM revision') {
            steps {
                checkout scm
            }
        }

        stage('Restore and Build') {
            steps {
                bat 'dotnet restore ServiceA/ServiceA.csproj'
                bat 'dotnet build ServiceA/ServiceA.csproj -c Release --no-restore'
                bat 'dotnet restore ServiceB/ServiceB.csproj'
                bat 'dotnet build ServiceB/ServiceB.csproj -c Release --no-restore'
            }
        }

        stage('Test') {
            steps {
                bat 'dotnet test SCM-4223.Tests/SCM-4223.Tests.csproj -c Release --logger "trx;LogFileName=tests.trx"'
            }
        }

        stage('Integration Smoke') {
            steps {
                bat 'powershell -NoProfile -ExecutionPolicy Bypass -File scripts\\integration-smoke.ps1'
            }
        }

        stage('Docker Compose Smoke') {
            steps {
                bat 'powershell -NoProfile -ExecutionPolicy Bypass -File scripts\\compose-smoke.ps1'
            }
        }

        stage('Build Images') {
            steps {
                bat 'docker build -t scm-4223-serviceb:%IMAGE_TAG% -f ServiceB/Dockerfile .'
                bat 'docker build -t scm-4223-servicea:%IMAGE_TAG% -f ServiceA/Dockerfile .'
            }
        }

        stage('Deploy to kind') {
            steps {
                bat 'kind load docker-image scm-4223-servicea:%IMAGE_TAG% scm-4223-serviceb:%IMAGE_TAG% --name scm-4223'
                bat 'kubectl set image deployment/servicea servicea=scm-4223-servicea:%IMAGE_TAG% -n scm-4223'
                bat 'kubectl set image deployment/serviceb serviceb=scm-4223-serviceb:%IMAGE_TAG% -n scm-4223'
                bat 'kubectl rollout restart deployment/servicea deployment/serviceb -n scm-4223'
                bat 'kubectl rollout status deployment/servicea -n scm-4223 --timeout=180s'
                bat 'kubectl rollout status deployment/serviceb -n scm-4223 --timeout=180s'
                bat 'kubectl get deployments,pods,services -n scm-4223'
            }
        }

        stage('Kubernetes Smoke') {
            steps {
                bat 'powershell -NoProfile -ExecutionPolicy Bypass -File scripts\\kubernetes-smoke.ps1'
            }
        }
    }

    post {
        always {
            archiveArtifacts artifacts: 'SCM-4223.Tests/TestResults/*.trx', allowEmptyArchive: true
        }
        success {
            echo 'SCM-4223 pipeline completed successfully.'
        }
        failure {
            echo 'SCM-4223 pipeline failed; inspect the Jenkins console output.'
        }
    }
}

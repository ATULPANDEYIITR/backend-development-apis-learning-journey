#include <algorithm>
#include <iostream>
#include <map>
#include <regex>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

using Labels = map<string, string>;

struct Namespace {
    string name;
    Labels labels;
};

struct Pod {
    string name;
    string namespaceName;
    string image;
    Labels labels;
    string status = "Running";
    string configMap;
    string secret;
};

struct Deployment {
    string name;
    string namespaceName;
    string image;
    int replicas;
    Labels selector;
    vector<string> pods;
};

struct Service {
    string name;
    string namespaceName;
    Labels selector;
    int port;
    int targetPort;
    string type;
};

struct ConfigMap {
    string name;
    string namespaceName;
    map<string, string> data;
};

struct Secret {
    string name;
    string namespaceName;
    map<string, string> data;
};

class KubernetesSimulator {
private:
    map<string, Namespace> namespaces;
    map<string, Pod> pods;
    map<string, Deployment> deployments;
    map<string, Service> services;
    map<string, ConfigMap> configMaps;
    map<string, Secret> secrets;

    static string makeKey(
        const string& namespaceName,
        const string& name
    ) {
        return namespaceName + "/" + name;
    }

    static void validateName(const string& name) {
        static const regex pattern(
            "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$"
        );

        if (
            name.empty() ||
            name.size() > 63 ||
            !regex_match(name, pattern)
        ) {
            throw invalid_argument("Invalid Kubernetes resource name: " + name);
        }
    }

    static void validateData(const map<string, string>& data) {
        if (data.empty()) {
            throw invalid_argument("Resource data cannot be empty.");
        }
    }

    void requireNamespace(const string& namespaceName) const {
        if (namespaces.find(namespaceName) == namespaces.end()) {
            throw invalid_argument("Namespace does not exist.");
        }
    }

public:
    KubernetesSimulator() {
        createNamespace("default");
        createNamespace("production");
    }

    void createNamespace(const string& name) {
        validateName(name);

        if (namespaces.count(name)) {
            throw invalid_argument("Namespace already exists.");
        }

        namespaces.emplace(name, Namespace{name, {}});
    }

    void createConfigMap(
        const string& name,
        const string& namespaceName,
        const map<string, string>& data
    ) {
        validateName(name);
        requireNamespace(namespaceName);
        validateData(data);

        string key = makeKey(namespaceName, name);

        if (configMaps.count(key)) {
            throw invalid_argument("ConfigMap already exists.");
        }

        configMaps.emplace(
            key,
            ConfigMap{name, namespaceName, data}
        );
    }

    void createSecret(
        const string& name,
        const string& namespaceName,
        const map<string, string>& data
    ) {
        validateName(name);
        requireNamespace(namespaceName);
        validateData(data);

        string key = makeKey(namespaceName, name);

        if (secrets.count(key)) {
            throw invalid_argument("Secret already exists.");
        }

        secrets.emplace(
            key,
            Secret{name, namespaceName, data}
        );
    }

    void createPod(
        const string& name,
        const string& namespaceName,
        const string& image,
        const Labels& labels,
        const string& configMap = "",
        const string& secret = ""
    ) {
        validateName(name);
        requireNamespace(namespaceName);

        if (image.empty()) {
            throw invalid_argument("Container image is required.");
        }

        string key = makeKey(namespaceName, name);

        if (pods.count(key)) {
            throw invalid_argument("Pod already exists.");
        }

        if (
            !configMap.empty() &&
            !configMaps.count(makeKey(namespaceName, configMap))
        ) {
            throw invalid_argument("ConfigMap does not exist.");
        }

        if (
            !secret.empty() &&
            !secrets.count(makeKey(namespaceName, secret))
        ) {
            throw invalid_argument("Secret does not exist.");
        }

        pods.emplace(
            key,
            Pod{
                name,
                namespaceName,
                image,
                labels,
                "Running",
                configMap,
                secret
            }
        );
    }

    void createDeployment(
        const string& name,
        const string& namespaceName,
        const string& image,
        int replicas,
        const Labels& selector
    ) {
        validateName(name);
        requireNamespace(namespaceName);

        if (image.empty() || selector.empty()) {
            throw invalid_argument("Image and selector are required.");
        }

        if (replicas < 0 || replicas > 100) {
            throw invalid_argument("Replicas must be between 0 and 100.");
        }

        string key = makeKey(namespaceName, name);

        if (deployments.count(key)) {
            throw invalid_argument("Deployment already exists.");
        }

        deployments.emplace(
            key,
            Deployment{
                name,
                namespaceName,
                image,
                0,
                selector,
                {}
            }
        );

        scaleDeployment(name, namespaceName, replicas);
    }

    void scaleDeployment(
        const string& name,
        const string& namespaceName,
        int replicas
    ) {
        string key = makeKey(namespaceName, name);

        auto it = deployments.find(key);

        if (it == deployments.end()) {
            throw invalid_argument("Deployment does not exist.");
        }

        if (replicas < 0 || replicas > 100) {
            throw invalid_argument("Replicas must be between 0 and 100.");
        }

        Deployment& deployment = it->second;

        while (static_cast<int>(deployment.pods.size()) > replicas) {
            string podName = deployment.pods.back();
            deployment.pods.pop_back();
            pods.erase(makeKey(namespaceName, podName));
        }

        while (static_cast<int>(deployment.pods.size()) < replicas) {
            string podName =
                name + "-" + to_string(deployment.pods.size());

            createPod(
                podName,
                namespaceName,
                deployment.image,
                deployment.selector
            );

            deployment.pods.push_back(podName);
        }

        deployment.replicas = replicas;
    }

    void createService(
        const string& name,
        const string& namespaceName,
        const Labels& selector,
        int port,
        int targetPort,
        const string& type = "ClusterIP"
    ) {
        validateName(name);
        requireNamespace(namespaceName);

        if (selector.empty()) {
            throw invalid_argument("Service selector cannot be empty.");
        }

        if (
            port < 1 || port > 65535 ||
            targetPort < 1 || targetPort > 65535
        ) {
            throw invalid_argument("Invalid service port.");
        }

        if (
            type != "ClusterIP" &&
            type != "NodePort" &&
            type != "LoadBalancer"
        ) {
            throw invalid_argument("Unsupported service type.");
        }

        string key = makeKey(namespaceName, name);

        if (services.count(key)) {
            throw invalid_argument("Service already exists.");
        }

        services.emplace(
            key,
            Service{
                name,
                namespaceName,
                selector,
                port,
                targetPort,
                type
            }
        );
    }

    vector<string> getEndpoints(
        const string& name,
        const string& namespaceName
    ) const {
        auto it = services.find(makeKey(namespaceName, name));

        if (it == services.end()) {
            throw invalid_argument("Service does not exist.");
        }

        vector<string> endpoints;
        const Service& service = it->second;

        for (const auto& entry : pods) {
            const Pod& pod = entry.second;

            if (
                pod.namespaceName != namespaceName ||
                pod.status != "Running"
            ) {
                continue;
            }

            bool matches = true;

            for (const auto& label : service.selector) {
                auto labelIt = pod.labels.find(label.first);

                if (
                    labelIt == pod.labels.end() ||
                    labelIt->second != label.second
                ) {
                    matches = false;
                    break;
                }
            }

            if (matches) {
                endpoints.push_back(pod.name);
            }
        }

        return endpoints;
    }

    void printSummary() const {
        cout << "\n=== KUBERNETES CLUSTER SUMMARY ===\n";

        cout << "\nNamespaces:\n";

        for (const auto& entry : namespaces) {
            cout << "  " << entry.first << '\n';
        }

        cout << "\nPods:\n";

        for (const auto& entry : pods) {
            const Pod& pod = entry.second;

            cout << "  " << pod.namespaceName << "/"
                 << pod.name
                 << " | Image: " << pod.image
                 << " | Status: " << pod.status << '\n';
        }

        cout << "\nDeployments:\n";

        for (const auto& entry : deployments) {
            const Deployment& deployment = entry.second;

            cout << "  " << deployment.namespaceName << "/"
                 << deployment.name
                 << " | Replicas: " << deployment.replicas
                 << " | Pods: " << deployment.pods.size() << '\n';
        }

        cout << "\nServices:\n";

        for (const auto& entry : services) {
            const Service& service = entry.second;

            cout << "  " << service.namespaceName << "/"
                 << service.name
                 << " | Type: " << service.type
                 << " | Port: " << service.port
                 << " | Endpoints: ";

            auto endpoints = getEndpoints(
                service.name,
                service.namespaceName
            );

            for (const string& endpoint : endpoints) {
                cout << endpoint << " ";
            }

            cout << '\n';
        }

        cout << "\nConfigMaps:\n";

        for (const auto& entry : configMaps) {
            cout << "  " << entry.first << '\n';
        }

        cout << "\nSecrets:\n";

        for (const auto& entry : secrets) {
            cout << "  " << entry.first
                 << " | Data: ********\n";
        }
    }
};

int main() {
    try {
        KubernetesSimulator cluster;

        cluster.createConfigMap(
            "app-config",
            "production",
            {
                {"APP_ENV", "production"},
                {"LOG_LEVEL", "info"}
            }
        );

        cluster.createSecret(
            "app-secret",
            "production",
            {
                {"API_KEY", "example-sensitive-value"}
            }
        );

        cluster.createPod(
            "standalone-pod",
            "default",
            "nginx:1.27",
            {{"app", "standalone"}}
        );

        cluster.createDeployment(
            "web",
            "production",
            "nginx:1.27",
            3,
            {{"app", "web"}}
        );

        cluster.createService(
            "web-service",
            "production",
            {{"app", "web"}},
            80,
            80
        );

        cluster.scaleDeployment("web", "production", 4);

        cluster.printSummary();

    } catch (const exception& error) {
        cerr << "Error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}

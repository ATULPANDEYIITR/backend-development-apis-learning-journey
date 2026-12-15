"use strict";

/**
 * Kubernetes Fundamentals Simulator
 *
 * Demonstrates Pods, Deployments, Services, Namespaces,
 * ConfigMaps and Secrets.
 *
 * Requirements: Node.js 18+
 */

const DNS_LABEL = /^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$/;

function validateName(name) {
    if (
        typeof name !== "string" ||
        name.length > 63 ||
        !DNS_LABEL.test(name)
    ) {
        throw new Error(`Invalid Kubernetes resource name: ${name}`);
    }
}

function validateObject(data, label) {
    if (
        data === null ||
        typeof data !== "object" ||
        Array.isArray(data) ||
        Object.keys(data).length === 0
    ) {
        throw new Error(`${label} must be a non-empty object.`);
    }

    for (const [key, value] of Object.entries(data)) {
        if (typeof key !== "string" || typeof value !== "string") {
            throw new Error(`${label} keys and values must be strings.`);
        }
    }
}

class KubernetesSimulator {
    constructor() {
        this.namespaces = new Map();
        this.pods = new Map();
        this.deployments = new Map();
        this.services = new Map();
        this.configMaps = new Map();
        this.secrets = new Map();

        this.createNamespace("default");
        this.createNamespace("production");
    }

    key(namespace, name) {
        return `${namespace}/${name}`;
    }

    requireNamespace(namespace) {
        if (!this.namespaces.has(namespace)) {
            throw new Error(`Namespace does not exist: ${namespace}`);
        }
    }

    createNamespace(name) {
        validateName(name);

        if (this.namespaces.has(name)) {
            throw new Error("Namespace already exists.");
        }

        this.namespaces.set(name, {
            name,
            labels: {}
        });
    }

    createConfigMap(name, namespace, data) {
        validateName(name);
        this.requireNamespace(namespace);
        validateObject(data, "ConfigMap");

        const key = this.key(namespace, name);

        if (this.configMaps.has(key)) {
            throw new Error("ConfigMap already exists.");
        }

        this.configMaps.set(key, {
            name,
            namespace,
            data: { ...data }
        });
    }

    createSecret(name, namespace, data) {
        validateName(name);
        this.requireNamespace(namespace);
        validateObject(data, "Secret");

        const key = this.key(namespace, name);

        if (this.secrets.has(key)) {
            throw new Error("Secret already exists.");
        }

        this.secrets.set(key, {
            name,
            namespace,
            data: { ...data }
        });
    }

    createPod(name, namespace, image, labels, configMap = null, secret = null) {
        validateName(name);
        this.requireNamespace(namespace);

        if (typeof image !== "string" || image.trim() === "") {
            throw new Error("Container image is required.");
        }

        if (
            labels === null ||
            typeof labels !== "object" ||
            Array.isArray(labels)
        ) {
            throw new Error("Pod labels must be an object.");
        }

        const key = this.key(namespace, name);

        if (this.pods.has(key)) {
            throw new Error("Pod already exists.");
        }

        if (configMap && !this.configMaps.has(this.key(namespace, configMap))) {
            throw new Error("Referenced ConfigMap does not exist.");
        }

        if (secret && !this.secrets.has(this.key(namespace, secret))) {
            throw new Error("Referenced Secret does not exist.");
        }

        this.pods.set(key, {
            name,
            namespace,
            image,
            labels: { ...labels },
            status: "Running",
            configMap,
            secret
        });
    }

    createDeployment(name, namespace, image, replicas, selector) {
        validateName(name);
        this.requireNamespace(namespace);

        if (
            !Number.isInteger(replicas) ||
            replicas < 0 ||
            replicas > 100
        ) {
            throw new Error("Replicas must be an integer between 0 and 100.");
        }

        if (typeof image !== "string" || !image.trim()) {
            throw new Error("Container image is required.");
        }

        validateObject(selector, "Deployment selector");

        const key = this.key(namespace, name);

        if (this.deployments.has(key)) {
            throw new Error("Deployment already exists.");
        }

        this.deployments.set(key, {
            name,
            namespace,
            image,
            replicas: 0,
            selector: { ...selector },
            pods: []
        });

        this.scaleDeployment(name, namespace, replicas);
    }

    scaleDeployment(name, namespace, replicas) {
        const key = this.key(namespace, name);
        const deployment = this.deployments.get(key);

        if (!deployment) {
            throw new Error("Deployment does not exist.");
        }

        if (
            !Number.isInteger(replicas) ||
            replicas < 0 ||
            replicas > 100
        ) {
            throw new Error("Replicas must be an integer between 0 and 100.");
        }

        while (deployment.pods.length > replicas) {
            const podName = deployment.pods.pop();
            this.pods.delete(this.key(namespace, podName));
        }

        while (deployment.pods.length < replicas) {
            const podName = `${name}-${deployment.pods.length}`;

            this.createPod(
                podName,
                namespace,
                deployment.image,
                deployment.selector
            );

            deployment.pods.push(podName);
        }

        deployment.replicas = replicas;
    }

    createService(
        name,
        namespace,
        selector,
        port,
        targetPort,
        type = "ClusterIP"
    ) {
        validateName(name);
        this.requireNamespace(namespace);
        validateObject(selector, "Service selector");

        if (
            !Number.isInteger(port) ||
            !Number.isInteger(targetPort) ||
            port < 1 ||
            port > 65535 ||
            targetPort < 1 ||
            targetPort > 65535
        ) {
            throw new Error("Ports must be integers between 1 and 65535.");
        }

        if (!["ClusterIP", "NodePort", "LoadBalancer"].includes(type)) {
            throw new Error("Unsupported Service type.");
        }

        const key = this.key(namespace, name);

        if (this.services.has(key)) {
            throw new Error("Service already exists.");
        }

        this.services.set(key, {
            name,
            namespace,
            selector: { ...selector },
            port,
            targetPort,
            type
        });
    }

    getServiceEndpoints(name, namespace) {
        const service = this.services.get(this.key(namespace, name));

        if (!service) {
            throw new Error("Service does not exist.");
        }

        const endpoints = [];

        for (const pod of this.pods.values()) {
            if (pod.namespace !== namespace || pod.status !== "Running") {
                continue;
            }

            const matches = Object.entries(service.selector).every(
                ([key, value]) => pod.labels[key] === value
            );

            if (matches) {
                endpoints.push(pod.name);
            }
        }

        return endpoints;
    }

    getSummary() {
        return {
            namespaces: [...this.namespaces.keys()],

            pods: [...this.pods.values()].map(pod => ({
                name: pod.name,
                namespace: pod.namespace,
                image: pod.image,
                status: pod.status
            })),

            deployments: [...this.deployments.values()].map(deployment => ({
                name: deployment.name,
                namespace: deployment.namespace,
                replicas: deployment.replicas,
                availablePods: deployment.pods.length
            })),

            services: [...this.services.values()].map(service => ({
                name: service.name,
                namespace: service.namespace,
                type: service.type,
                port: service.port,
                endpoints: this.getServiceEndpoints(
                    service.name,
                    service.namespace
                )
            })),

            configMaps: [...this.configMaps.keys()],

            secrets: [...this.secrets.values()].map(secret => ({
                name: secret.name,
                namespace: secret.namespace,
                data: Object.fromEntries(
                    Object.keys(secret.data).map(key => [key, "********"])
                )
            }))
        };
    }
}

function main() {
    const cluster = new KubernetesSimulator();

    cluster.createConfigMap("app-config", "production", {
        APP_ENV: "production",
        LOG_LEVEL: "info"
    });

    cluster.createSecret("app-secret", "production", {
        API_KEY: "example-sensitive-value"
    });

    cluster.createPod(
        "standalone-pod",
        "default",
        "nginx:1.27",
        { app: "standalone" }
    );

    cluster.createDeployment(
        "web",
        "production",
        "nginx:1.27",
        3,
        { app: "web" }
    );

    cluster.createService(
        "web-service",
        "production",
        { app: "web" },
        80,
        80
    );

    cluster.scaleDeployment("web", "production", 4);

    process.stdout.write(
        JSON.stringify(cluster.getSummary(), null, 2) + "\n"
    );
}

try {
    main();
} catch (error) {
    console.error(`Error: ${error.message}`);
    process.exitCode = 1;
}

#include <algorithm>
#include <chrono>
#include <cctype>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Docker Fundamentals: C++17 resource and lifecycle engine.
 *
 * Domain model:
 * Dockerfile -> Image -> Container
 *                     -> Volumes
 *                     -> Networks
 *
 * Includes resource validation, state transitions, storage persistence,
 * network connectivity, and deployment eligibility.
 */

enum class ContainerState {
    Created,
    Running,
    Stopped,
    Removed
};

enum class RestartPolicy {
    No,
    Always,
    OnFailure
};

std::string toString(ContainerState state) {
    switch (state) {
        case ContainerState::Created: return "created";
        case ContainerState::Running: return "running";
        case ContainerState::Stopped: return "stopped";
        case ContainerState::Removed: return "removed";
    }
    throw std::logic_error("Unknown container state");
}

class DockerException : public std::runtime_error {
public:
    explicit DockerException(const std::string& message)
        : std::runtime_error(message) {}
};

struct Dockerfile {
    std::vector<std::string> instructions;

    static const std::set<std::string>& supported() {
        static const std::set<std::string> values = {
            "FROM", "WORKDIR", "COPY", "RUN",
            "ENV", "EXPOSE", "CMD", "ENTRYPOINT", "USER"
        };
        return values;
    }

    void validate() const {
        if (instructions.empty()) {
            throw DockerException("Dockerfile cannot be empty");
        }

        bool hasFrom = false;

        for (const auto& raw : instructions) {
            std::istringstream stream(raw);
            std::string instruction;
            std::string argument;

            if (!(stream >> instruction)) continue;

            if (instruction[0] == '#') continue;

            std::transform(
                instruction.begin(),
                instruction.end(),
                instruction.begin(),
                [](unsigned char c) {
                    return static_cast<char>(std::toupper(c));
                }
            );

            if (!supported().count(instruction)) {
                throw DockerException(
                    "Unsupported instruction: " + instruction
                );
            }

            if (!(stream >> argument)) {
                throw DockerException(
                    "Missing argument: " + instruction
                );
            }

            if (instruction == "FROM") {
                hasFrom = true;
            }
        }

        if (!hasFrom) {
            throw DockerException("Dockerfile requires FROM");
        }
    }

    std::vector<std::string> layers() const {
        validate();

        std::vector<std::string> result;

        for (const auto& line : instructions) {
            if (line.empty()) continue;

            std::istringstream stream(line);
            std::string first;
            stream >> first;

            if (first.empty() || first[0] == '#') continue;

            result.push_back(line);
        }

        return result;
    }

    std::string baseImage() const {
        for (const auto& line : instructions) {
            std::istringstream stream(line);
            std::string instruction;
            std::string argument;

            stream >> instruction >> argument;

            if (instruction == "FROM") {
                return argument;
            }
        }

        throw DockerException("Base image not found");
    }
};

struct Image {
    std::string id;
    std::string name;
    std::string tag;
    std::string baseImage;
    std::vector<std::string> layers;

    std::string reference() const {
        return name + ":" + tag;
    }
};

struct Volume {
    std::string name;
    std::map<std::string, std::string> files;
    std::set<std::string> attachedContainers;
};

struct Network {
    std::string name;
    std::string driver;
    std::set<std::string> attachedContainers;
};

struct Container {
    std::string id;
    std::string name;
    std::string imageId;
    ContainerState state = ContainerState::Created;
    std::map<std::string, std::string> environment;
    std::set<std::string> volumes;
    std::set<std::string> networks;
    RestartPolicy restartPolicy = RestartPolicy::No;
    int exitCode = -1;
};

class DockerEngine {
private:
    std::map<std::string, Image> images;
    std::map<std::string, Container> containers;
    std::map<std::string, Volume> volumes;
    std::map<std::string, Network> networks;
    std::map<std::string, std::string> names;
    std::vector<std::string> events;
    unsigned long long sequence = 1;

    static bool validName(const std::string& name) {
        if (name.empty() || name.size() > 63) return false;

        if (!std::isalnum(static_cast<unsigned char>(name.front()))) {
            return false;
        }

        return std::all_of(
            name.begin(),
            name.end(),
            [](unsigned char c) {
                return std::isalnum(c) ||
                       c == '_' || c == '.' || c == '-';
            }
        );
    }

    static void validateName(const std::string& name) {
        if (!validName(name)) {
            throw DockerException("Invalid resource name: " + name);
        }
    }

    std::string generateId(const std::string& prefix) {
        std::ostringstream out;
        out << prefix << std::hex << sequence++;
        return out.str();
    }

    void record(const std::string& event) {
        events.push_back(event);
    }

    Container& getContainer(const std::string& id) {
        auto it = containers.find(id);

        if (it == containers.end()) {
            throw DockerException("Container not found: " + id);
        }

        return it->second;
    }

public:
    Image buildImage(
        const std::string& name,
        const std::string& tag,
        const Dockerfile& dockerfile
    ) {
        validateName(name);
        validateName(tag);
        dockerfile.validate();

        Image image;
        image.id = generateId("img-");
        image.name = name;
        image.tag = tag;
        image.baseImage = dockerfile.baseImage();
        image.layers = dockerfile.layers();

        images.emplace(image.id, image);
        record("image built: " + image.reference());

        return image;
    }

    void createVolume(const std::string& name) {
        validateName(name);

        if (volumes.count(name)) {
            throw DockerException("Volume already exists");
        }

        volumes.emplace(name, Volume{name, {}, {}});
        record("volume created: " + name);
    }

    void createNetwork(
        const std::string& name,
        const std::string& driver = "bridge"
    ) {
        validateName(name);

        if (networks.count(name)) {
            throw DockerException("Network already exists");
        }

        if (driver != "bridge" &&
            driver != "host" &&
            driver != "none") {
            throw DockerException("Unsupported network driver");
        }

        networks.emplace(name, Network{name, driver, {}});
        record("network created: " + name);
    }

    Container runContainer(
        const std::string& name,
        const std::string& imageId,
        const std::set<std::string>& volumeNames,
        const std::set<std::string>& networkNames,
        const std::map<std::string, std::string>& environment,
        RestartPolicy policy = RestartPolicy::No
    ) {
        validateName(name);

        if (names.count(name)) {
            throw DockerException("Container name already exists");
        }

        if (!images.count(imageId)) {
            throw DockerException("Image not found");
        }

        for (const auto& volume : volumeNames) {
            if (!volumes.count(volume)) {
                throw DockerException("Unknown volume: " + volume);
            }
        }

        for (const auto& network : networkNames) {
            if (!networks.count(network)) {
                throw DockerException("Unknown network: " + network);
            }
        }

        for (const auto& [key, value] : environment) {
            if (key.empty() ||
                !(std::isalpha(static_cast<unsigned char>(key[0])) ||
                  key[0] == '_')) {
                throw DockerException("Invalid environment variable");
            }

            for (unsigned char c : key) {
                if (!std::isalnum(c) && c != '_') {
                    throw DockerException("Invalid environment key");
                }
            }

            if (value.find('\0') != std::string::npos) {
                throw DockerException("Invalid environment value");
            }
        }

        Container container;
        container.id = generateId("ctr-");
        container.name = name;
        container.imageId = imageId;
        container.state = ContainerState::Running;
        container.environment = environment;
        container.volumes = volumeNames;
        container.networks = networkNames;
        container.restartPolicy = policy;

        // Resource attachments occur only after all validation succeeds.
        const std::string id = container.id;

        containers.emplace(id, container);
        names.emplace(name, id);

        for (const auto& volume : volumeNames) {
            volumes.at(volume).attachedContainers.insert(id);
        }

        for (const auto& network : networkNames) {
            networks.at(network).attachedContainers.insert(id);
        }

        record("container started: " + name);
        return containers.at(id);
    }

    void stopContainer(const std::string& id) {
        Container& container = getContainer(id);

        if (container.state != ContainerState::Running) {
            throw DockerException("Container is not running");
        }

        container.state = ContainerState::Stopped;
        container.exitCode = 0;
        record("container stopped: " + container.name);
    }

    void startContainer(const std::string& id) {
        Container& container = getContainer(id);

        if (container.state != ContainerState::Stopped) {
            throw DockerException("Container cannot be started");
        }

        container.state = ContainerState::Running;
        container.exitCode = -1;
        record("container started: " + container.name);
    }

    void restartContainer(const std::string& id) {
        Container& container = getContainer(id);

        if (container.state == ContainerState::Running) {
            stopContainer(id);
        }

        startContainer(id);
    }

    void removeContainer(const std::string& id) {
        Container& container = getContainer(id);

        if (container.state == ContainerState::Running) {
            throw DockerException("Stop container before removal");
        }

        for (const auto& volume : container.volumes) {
            volumes.at(volume).attachedContainers.erase(id);
        }

        for (const auto& network : container.networks) {
            networks.at(network).attachedContainers.erase(id);
        }

        container.state = ContainerState::Removed;
        names.erase(container.name);

        record("container removed: " + container.name);
    }

    void writeVolume(
        const std::string& volumeName,
        const std::string& filename,
        const std::string& content
    ) {
        auto it = volumes.find(volumeName);

        if (it == volumes.end()) {
            throw DockerException("Volume not found");
        }

        if (filename.empty() ||
            filename.front() == '/' ||
            filename.find("..") != std::string::npos) {
            throw DockerException("Unsafe volume filename");
        }

        it->second.files[filename] = content;
        record("volume data written: " + volumeName);
    }

    std::string readVolume(
        const std::string& volumeName,
        const std::string& filename
    ) const {
        auto volume = volumes.find(volumeName);

        if (volume == volumes.end()) {
            throw DockerException("Volume not found");
        }

        auto file = volume->second.files.find(filename);

        if (file == volume->second.files.end()) {
            throw DockerException("Volume file not found");
        }

        return file->second;
    }

    bool canCommunicate(
        const std::string& firstId,
        const std::string& secondId
    ) {
        const Container& first = getContainer(firstId);
        const Container& second = getContainer(secondId);

        if (first.state != ContainerState::Running ||
            second.state != ContainerState::Running) {
            return false;
        }

        std::vector<std::string> shared;

        std::set_intersection(
            first.networks.begin(),
            first.networks.end(),
            second.networks.begin(),
            second.networks.end(),
            std::back_inserter(shared)
        );

        return !shared.empty();
    }

    void printInventory() const {
        std::cout << "\nDOCKER ENGINE INVENTORY\n";
        std::cout << "-----------------------\n";

        std::cout << "Images: " << images.size() << '\n';
        std::cout << "Containers: " << containers.size() << '\n';
        std::cout << "Volumes: " << volumes.size() << '\n';
        std::cout << "Networks: " << networks.size() << '\n';

        for (const auto& [id, container] : containers) {
            std::cout
                << container.name
                << " [" << id << "] "
                << toString(container.state)
                << '\n';
        }

        std::cout << "Events: " << events.size() << '\n';
    }
};

int main() {
    try {
        DockerEngine engine;

        Dockerfile dockerfile{{
            "FROM nginx:alpine",
            "WORKDIR /usr/share/nginx/html",
            "COPY index.html .",
            "ENV APP_ENV=production",
            "EXPOSE 80",
            "CMD nginx -g daemon off;"
        }};

        Image image = engine.buildImage(
            "inventory-web",
            "1.0",
            dockerfile
        );

        engine.createVolume("web-content");
        engine.createNetwork("frontend");

        Container web = engine.runContainer(
            "web-server",
            image.id,
            {"web-content"},
            {"frontend"},
            {{"APP_ENV", "production"}},
            RestartPolicy::Always
        );

        Container second = engine.runContainer(
            "web-worker",
            image.id,
            {},
            {"frontend"},
            {{"APP_ENV", "production"}}
        );

        engine.writeVolume(
            "web-content",
            "index.html",
            "<h1>Inventory Service</h1>"
        );

        std::cout << "Image: " << image.reference() << '\n';
        std::cout << "Image ID: " << image.id << '\n';
        std::cout << "Base image: " << image.baseImage << '\n';
        std::cout << "Layers: " << image.layers.size() << '\n';

        std::cout
            << "Network connectivity: "
            << (engine.canCommunicate(web.id, second.id) ? "YES" : "NO")
            << '\n';

        engine.stopContainer(second.id);

        std::cout
            << "Connectivity after worker stops: "
            << (engine.canCommunicate(web.id, second.id) ? "YES" : "NO")
            << '\n';

        engine.startContainer(second.id);
        engine.stopContainer(second.id);
        engine.removeContainer(second.id);

        std::cout
            << "Persistent volume content: "
            << engine.readVolume("web-content", "index.html")
            << '\n';

        engine.stopContainer(web.id);
        engine.removeContainer(web.id);

        std::cout
            << "Volume after container removal: "
            << engine.readVolume("web-content", "index.html")
            << '\n';

        engine.printInventory();

        // Negative test: a running container cannot be removed.
        Container test = engine.runContainer(
            "validation-test",
            image.id,
            {},
            {},
            {}
        );

        try {
            engine.removeContainer(test.id);
            throw DockerException("Expected removal failure did not occur");
        } catch (const DockerException& error) {
            if (std::string(error.what()).find("Stop container") ==
                std::string::npos) {
                throw;
            }

            std::cout << "Running-container removal restriction: verified\n";
        }

        engine.stopContainer(test.id);
        engine.removeContainer(test.id);

        std::cout << "Docker engine simulation completed.\n";

    } catch (const std::exception& error) {
        std::cerr << "Execution error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}

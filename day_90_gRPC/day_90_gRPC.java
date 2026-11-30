import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.NoSuchElementException;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Function;

// ============================================================
// 1. RPC STATUS AND EXCEPTION MODEL
// ============================================================

enum StatusCode {
    OK,
    CANCELLED,
    INVALID_ARGUMENT,
    DEADLINE_EXCEEDED,
    NOT_FOUND,
    PERMISSION_DENIED,
    RESOURCE_EXHAUSTED,
    UNIMPLEMENTED,
    INTERNAL,
    UNAVAILABLE
}

final class RpcException extends RuntimeException {
    private final StatusCode status;

    public RpcException(StatusCode status, String message) {
        super(message);
        this.status = Objects.requireNonNull(status);
    }

    public StatusCode getStatus() {
        return status;
    }
}

// ============================================================
// 2. PROTOCOL BUFFER WIRE ENCODER
// ============================================================

final class ProtoWriter {
    private final List<Byte> output = new ArrayList<>();

    private void writeVarint(long value) {
        if (value < 0) {
            throw new IllegalArgumentException(
                "Unsigned varint cannot be negative"
            );
        }

        while (value > 127) {
            output.add((byte) ((value & 127) | 128));
            value >>>= 7;
        }

        output.add((byte) value);
    }

    public ProtoWriter writeInteger(int field, long value) {
        validateField(field);

        writeVarint((long) field << 3);
        writeVarint(value);

        return this;
    }

    public ProtoWriter writeString(int field, String value) {
        validateField(field);

        byte[] bytes = value.getBytes(StandardCharsets.UTF_8);

        writeVarint(((long) field << 3) | 2);
        writeVarint(bytes.length);

        for (byte b : bytes) {
            output.add(b);
        }

        return this;
    }

    private void validateField(int field) {
        if (field <= 0 || field > 536870911) {
            throw new IllegalArgumentException(
                "Invalid protobuf field number"
            );
        }
    }

    public byte[] toByteArray() {
        byte[] result = new byte[output.size()];

        for (int i = 0; i < output.size(); i++) {
            result[i] = output.get(i);
        }

        return result;
    }
}

// ============================================================
// 3. PROTOCOL BUFFER DECODER
// ============================================================

final class ProtoReader {
    record Field(int number, int wireType, long integer, byte[] bytes) {}

    private final byte[] data;
    private int position;

    public ProtoReader(byte[] data) {
        this.data = Objects.requireNonNull(data);
    }

    private long readVarint() {
        long result = 0;
        int shift = 0;

        while (position < data.length && shift < 64) {
            int value = data[position++] & 255;

            result |= (long) (value & 127) << shift;

            if ((value & 128) == 0) {
                return result;
            }

            shift += 7;
        }

        throw new IllegalArgumentException(
            "Invalid or incomplete varint"
        );
    }

    public List<Field> readAll() {
        List<Field> fields = new ArrayList<>();

        while (position < data.length) {
            long key = readVarint();

            int number = (int) (key >>> 3);
            int wire = (int) (key & 7);

            if (number <= 0 || number > 536870911) {
                throw new IllegalArgumentException(
                    "Invalid protobuf field number"
                );
            }

            if (wire == 0) {
                fields.add(
                    new Field(number, wire, readVarint(), null)
                );
            } else if (wire == 2) {
                long length = readVarint();

                if (length > data.length - position) {
                    throw new IllegalArgumentException(
                        "Truncated protobuf field"
                    );
                }

                int size = Math.toIntExact(length);

                byte[] bytes = new byte[size];

                System.arraycopy(
                    data,
                    position,
                    bytes,
                    0,
                    size
                );

                position += size;

                fields.add(
                    new Field(number, wire, 0, bytes)
                );
            } else {
                throw new IllegalArgumentException(
                    "Unsupported wire type: " + wire
                );
            }
        }

        return fields;
    }
}

// ============================================================
// 4. DOMAIN MESSAGE RECORDS
// ============================================================

record UserRequest(long userId) {
    UserRequest {
        if (userId <= 0) {
            throw new IllegalArgumentException(
                "User ID must be positive"
            );
        }
    }

    byte[] serialize() {
        return new ProtoWriter()
            .writeInteger(1, userId)
            .toByteArray();
    }

    static UserRequest deserialize(byte[] bytes) {
        for (ProtoReader.Field field :
                new ProtoReader(bytes).readAll()) {

            if (field.number() == 1 && field.wireType() == 0) {
                return new UserRequest(field.integer());
            }
        }

        throw new IllegalArgumentException(
            "Missing user_id field"
        );
    }
}

record User(long userId, String name, String email) {
    User {
        if (userId <= 0) {
            throw new IllegalArgumentException("Invalid user ID");
        }

        if (name == null || name.isBlank()) {
            throw new IllegalArgumentException("Invalid name");
        }

        if (
            email == null ||
            !email.matches("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$")
        ) {
            throw new IllegalArgumentException("Invalid email");
        }
    }

    byte[] serialize() {
        return new ProtoWriter()
            .writeInteger(1, userId)
            .writeString(2, name)
            .writeString(3, email)
            .toByteArray();
    }

    static User deserialize(byte[] bytes) {
        Long id = null;
        String name = null;
        String email = null;

        for (ProtoReader.Field field :
                new ProtoReader(bytes).readAll()) {

            if (field.number() == 1 && field.wireType() == 0) {
                id = field.integer();
            } else if (
                field.number() == 2 && field.wireType() == 2
            ) {
                name = new String(
                    field.bytes(),
                    StandardCharsets.UTF_8
                );
            } else if (
                field.number() == 3 && field.wireType() == 2
            ) {
                email = new String(
                    field.bytes(),
                    StandardCharsets.UTF_8
                );
            }
        }

        if (id == null || name == null || email == null) {
            throw new IllegalArgumentException(
                "Incomplete User message"
            );
        }

        return new User(id, name, email);
    }
}

// ============================================================
// 5. RPC CONTEXT
// ============================================================

final class RpcContext {
    private final Map<String, String> metadata;
    private final Instant deadline;
    private final AtomicBoolean cancelled = new AtomicBoolean(false);

    public RpcContext(
        Map<String, String> metadata,
        Duration timeout
    ) {
        if (timeout.isNegative() || timeout.isZero()) {
            throw new IllegalArgumentException(
                "Timeout must be positive"
            );
        }

        this.metadata = Collections.unmodifiableMap(
            new HashMap<>(metadata)
        );

        this.deadline = Instant.now().plus(timeout);
    }

    public Map<String, String> metadata() {
        return metadata;
    }

    public void cancel() {
        cancelled.set(true);
    }

    public void checkActive() {
        if (cancelled.get()) {
            throw new RpcException(
                StatusCode.CANCELLED,
                "RPC cancelled"
            );
        }

        if (Instant.now().isAfter(deadline)) {
            throw new RpcException(
                StatusCode.DEADLINE_EXCEEDED,
                "RPC deadline exceeded"
            );
        }
    }

    public Duration remainingTime() {
        Duration remaining = Duration.between(
            Instant.now(),
            deadline
        );

        return remaining.isNegative()
            ? Duration.ZERO
            : remaining;
    }
}

// ============================================================
// 6. RPC METHOD DESCRIPTORS
// ============================================================

enum RpcType {
    UNARY,
    SERVER_STREAMING,
    CLIENT_STREAMING,
    BIDI_STREAMING
}

record MethodDescriptor(
    String name,
    RpcType type
) {
    MethodDescriptor {
        if (name == null || name.isBlank()) {
            throw new IllegalArgumentException(
                "Method name required"
            );
        }

        Objects.requireNonNull(type);
    }
}

// ============================================================
// 7. STREAM IMPLEMENTATION
// ============================================================

final class RpcStream<T> implements Iterator<T>, AutoCloseable {
    private final ArrayDeque<T> queue;
    private final RpcContext context;
    private boolean closed;

    public RpcStream(
        List<T> messages,
        RpcContext context
    ) {
        this.queue = new ArrayDeque<>(messages);
        this.context = context;
    }

    @Override
    public boolean hasNext() {
        context.checkActive();

        return !closed && !queue.isEmpty();
    }

    @Override
    public T next() {
        if (!hasNext()) {
            throw new NoSuchElementException(
                "Stream exhausted"
            );
        }

        return queue.removeFirst();
    }

    public int remaining() {
        return queue.size();
    }

    @Override
    public void close() {
        queue.clear();
        closed = true;
    }
}

// ============================================================
// 8. SERVICE INTERFACE
// ============================================================

interface UserService {
    User getUser(UserRequest request, RpcContext context);

    RpcStream<User> listUsers(RpcContext context);

    long uploadUsers(
        RpcStream<User> requests,
        RpcContext context
    );

    RpcStream<User> synchronizeUsers(
        RpcStream<UserRequest> requests,
        RpcContext context
    );
}

// ============================================================
// 9. ENTERPRISE SERVICE IMPLEMENTATION
// ============================================================

final class UserServiceImpl implements UserService {
    private final Map<Long, User> users =
        new ConcurrentHashMap<>();

    public UserServiceImpl() {
        users.put(1L, new User(
            1, "Alice", "alice@example.com"
        ));

        users.put(2L, new User(
            2, "Bob", "bob@example.com"
        ));

        users.put(3L, new User(
            3, "Charlie", "charlie@example.com"
        ));

        users.put(4L, new User(
            4, "Diana", "diana@example.com"
        ));
    }

    @Override
    public User getUser(
        UserRequest request,
        RpcContext context
    ) {
        context.checkActive();

        User user = users.get(request.userId());

        if (user == null) {
            throw new RpcException(
                StatusCode.NOT_FOUND,
                "User not found"
            );
        }

        return user;
    }

    @Override
    public RpcStream<User> listUsers(RpcContext context) {
        context.checkActive();

        List<User> result = users.values()
            .stream()
            .sorted((a, b) ->
                Long.compare(a.userId(), b.userId())
            )
            .toList();

        return new RpcStream<>(result, context);
    }

    @Override
    public long uploadUsers(
        RpcStream<User> requests,
        RpcContext context
    ) {
        Set<Long> seen = new HashSet<>();
        long count = 0;

        try (requests) {
            while (requests.hasNext()) {
                context.checkActive();

                User user = requests.next();

                if (!seen.add(user.userId())) {
                    throw new RpcException(
                        StatusCode.INVALID_ARGUMENT,
                        "Duplicate user in upload"
                    );
                }

                count++;
            }
        }

        return count;
    }

    @Override
    public RpcStream<User> synchronizeUsers(
        RpcStream<UserRequest> requests,
        RpcContext context
    ) {
        List<User> responses = new ArrayList<>();

        try (requests) {
            while (requests.hasNext()) {
                context.checkActive();

                responses.add(
                    getUser(requests.next(), context)
                );
            }
        }

        return new RpcStream<>(responses, context);
    }
}

// ============================================================
// 10. SERVER REGISTRY AND POLICY ENGINE
// ============================================================

final class RpcServer {
    private final Map<String, MethodDescriptor> methods =
        new ConcurrentHashMap<>();

    private volatile boolean running;

    public void register(
        String name,
        RpcType type
    ) {
        MethodDescriptor descriptor =
            new MethodDescriptor(name, type);

        if (methods.putIfAbsent(name, descriptor) != null) {
            throw new IllegalArgumentException(
                "Duplicate RPC registration"
            );
        }
    }

    public void start() {
        running = true;
        System.out.println("RPC server started");
    }

    public void stop() {
        running = false;
        System.out.println("RPC server stopped");
    }

    public void validate(
        String name,
        RpcType expected
    ) {
        if (!running) {
            throw new RpcException(
                StatusCode.UNAVAILABLE,
                "Server unavailable"
            );
        }

        MethodDescriptor descriptor = methods.get(name);

        if (descriptor == null) {
            throw new RpcException(
                StatusCode.UNIMPLEMENTED,
                "Unknown method"
            );
        }

        if (descriptor.type() != expected) {
            throw new RpcException(
                StatusCode.INVALID_ARGUMENT,
                "RPC type mismatch"
            );
        }
    }
}

// ============================================================
// 11. INTERCEPTOR AND AUTHORIZATION
// ============================================================

interface RpcInterceptor {
    void intercept(RpcContext context);
}

final class AuthenticationInterceptor
    implements RpcInterceptor {

    @Override
    public void intercept(RpcContext context) {
        String token = context.metadata().get("authorization");

        if (!"service-secret".equals(token)) {
            throw new RpcException(
                StatusCode.PERMISSION_DENIED,
                "Invalid service credentials"
            );
        }
    }
}

// ============================================================
// 12. CLIENT STUB
// ============================================================

final class UserServiceStub {
    private final RpcServer server;
    private final UserService service;
    private final RpcInterceptor interceptor;

    public UserServiceStub(
        RpcServer server,
        UserService service,
        RpcInterceptor interceptor
    ) {
        this.server = server;
        this.service = service;
        this.interceptor = interceptor;
    }

    private RpcContext createContext() {
        return new RpcContext(
            Map.of(
                "authorization", "service-secret",
                "client", "java-enterprise-client"
            ),
            Duration.ofSeconds(5)
        );
    }

    private void authorize(RpcContext context) {
        interceptor.intercept(context);
    }

    public User getUser(long id) {
        server.validate("GetUser", RpcType.UNARY);

        RpcContext context = createContext();
        authorize(context);

        UserRequest request = UserRequest.deserialize(
            new UserRequest(id).serialize()
        );

        User response = service.getUser(request, context);

        return User.deserialize(response.serialize());
    }

    public RpcStream<User> listUsers() {
        server.validate(
            "ListUsers",
            RpcType.SERVER_STREAMING
        );

        RpcContext context = createContext();
        authorize(context);

        return service.listUsers(context);
    }

    public long uploadUsers(List<User> users) {
        server.validate(
            "UploadUsers",
            RpcType.CLIENT_STREAMING
        );

        RpcContext context = createContext();
        authorize(context);

        RpcStream<User> stream = new RpcStream<>(
            users,
            context
        );

        return service.uploadUsers(stream, context);
    }

    public RpcStream<User> synchronizeUsers(
        List<UserRequest> requests
    ) {
        server.validate(
            "SynchronizeUsers",
            RpcType.BIDI_STREAMING
        );

        RpcContext context = createContext();
        authorize(context);

        RpcStream<UserRequest> stream = new RpcStream<>(
            requests,
            context
        );

        return service.synchronizeUsers(stream, context);
    }
}

// ============================================================
// 13. CONCURRENT REQUEST EXECUTION
// ============================================================

final class ConcurrentRpcExecutor {
    private final ExecutorService executor =
        Executors.newFixedThreadPool(4);

    public List<Future<User>> execute(
        UserServiceStub stub,
        List<Long> userIds
    ) {
        List<Future<User>> futures = new ArrayList<>();

        for (long id : userIds) {
            futures.add(
                executor.submit(() -> stub.getUser(id))
            );
        }

        return futures;
    }

    public void shutdown() {
        executor.shutdown();
    }
}

// ============================================================
// 14. TESTING
// ============================================================

final class RpcTests {
    public static void run() {
        User original = new User(
            10,
            "Test User",
            "test@example.com"
        );

        User decoded = User.deserialize(original.serialize());

        if (!original.equals(decoded)) {
            throw new AssertionError(
                "Protocol message round trip failed"
            );
        }

        UserRequest request = new UserRequest(20);

        if (
            UserRequest.deserialize(request.serialize())
                .userId() != 20
        ) {
            throw new AssertionError(
                "Request serialization failed"
            );
        }

        try {
            new User(0, "Invalid", "invalid@example.com");

            throw new AssertionError(
                "Invalid user accepted"
            );
        } catch (IllegalArgumentException expected) {
            // Expected.
        }

        System.out.println("All Java 17 tests passed");
    }
}

// ============================================================
// 15. APPLICATION ENTRY POINT
// ============================================================

public class GrpcEnterpriseDemo {

    public static void main(String[] args) {
        RpcTests.run();

        UserServiceImpl service = new UserServiceImpl();
        RpcServer server = new RpcServer();

        server.register("GetUser", RpcType.UNARY);

        server.register(
            "ListUsers",
            RpcType.SERVER_STREAMING
        );

        server.register(
            "UploadUsers",
            RpcType.CLIENT_STREAMING
        );

        server.register(
            "SynchronizeUsers",
            RpcType.BIDI_STREAMING
        );

        server.start();

        UserServiceStub stub = new UserServiceStub(
            server,
            service,
            new AuthenticationInterceptor()
        );

        try {
            System.out.println("\nUNARY RPC");

            System.out.println(stub.getUser(1));

            System.out.println("\nSERVER STREAMING RPC");

            try (RpcStream<User> stream = stub.listUsers()) {
                while (stream.hasNext()) {
                    System.out.println(stream.next());
                }
            }

            System.out.println("\nCLIENT STREAMING RPC");

            long uploaded = stub.uploadUsers(
                List.of(
                    new User(
                        10,
                        "Emma",
                        "emma@example.com"
                    ),
                    new User(
                        11,
                        "Frank",
                        "frank@example.com"
                    )
                )
            );

            System.out.println("Received: " + uploaded);

            System.out.println("\nBIDIRECTIONAL STREAMING RPC");

            try (
                RpcStream<User> responses =
                    stub.synchronizeUsers(
                        List.of(
                            new UserRequest(1),
                            new UserRequest(2),
                            new UserRequest(3)
                        )
                    )
            ) {
                while (responses.hasNext()) {
                    System.out.println(responses.next());
                }
            }

            System.out.println("\nCONCURRENT REQUESTS");

            ConcurrentRpcExecutor concurrent =
                new ConcurrentRpcExecutor();

            try {
                List<Future<User>> results = concurrent.execute(
                    stub,
                    List.of(1L, 2L, 3L)
                );

                for (Future<User> result : results) {
                    System.out.println(result.get());
                }
            } catch (Exception error) {
                System.err.println(error.getMessage());
            } finally {
                concurrent.shutdown();
            }

            System.out.println("\nERROR HANDLING");

            try {
                stub.getUser(999);
            } catch (RpcException error) {
                System.out.println(
                    error.getStatus() + ": " + error.getMessage()
                );
            }

        } catch (Exception error) {
            System.err.println(
                "Application failure: " + error.getMessage()
            );
        } finally {
            server.stop();
        }
    }
}

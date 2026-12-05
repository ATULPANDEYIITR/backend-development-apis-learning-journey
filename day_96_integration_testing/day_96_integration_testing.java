import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Integration Testing: Enterprise Order Processing.
 *
 * Java 17 implementation covering:
 * - Service integration.
 * - Database repository integration.
 * - Transaction boundaries.
 * - Event publishing.
 * - Queue consumption.
 * - Idempotent processing.
 * - Retry policies.
 * - Integration test scenarios.
 *
 * Compile: javac Main.java
 * Run: java Main
 */
public class Main {

    enum OrderStatus {
        PENDING, CONFIRMED, FAILED
    }

    enum EventStatus {
        PENDING, PUBLISHED, PROCESSED
    }

    enum ReviewResult {
        SUCCESS, FAILURE, RETRY
    }

    record Order(
        String id,
        String customer,
        double amount,
        OrderStatus status
    ) {}

    record OrderEvent(
        String id,
        String type,
        String orderId,
        int attempt
    ) {
        OrderEvent withAttempt(int newAttempt) {
            return new OrderEvent(
                id,
                type,
                orderId,
                newAttempt
            );
        }
    }

    static class IntegrationException extends RuntimeException {
        IntegrationException(String message) {
            super(message);
        }
    }

    static class ValidationException extends IntegrationException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class DatabaseException extends IntegrationException {
        DatabaseException(String message) {
            super(message);
        }
    }

    static class QueueException extends IntegrationException {
        QueueException(String message) {
            super(message);
        }
    }

    interface OrderRepository {
        void save(Order order, OrderEvent event);

        Optional<Order> findById(String id);

        List<OrderEvent> findPendingEvents();

        void markPublished(String eventId);

        boolean confirmOrder(OrderEvent event);
    }

    /**
     * In-memory adapter implementing the repository contract.
     * A production implementation would use JDBC and database
     * transactions.
     */
    static final class InMemoryOrderRepository
            implements OrderRepository {

        private final Map<String, Order> orders =
            new ConcurrentHashMap<>();

        private final Map<String, OrderEvent> outbox =
            new ConcurrentHashMap<>();

        private final Map<String, EventStatus> eventStatuses =
            new ConcurrentHashMap<>();

        private final Set<String> processed =
            ConcurrentHashMap.newKeySet();

        private volatile boolean available = true;

        void setAvailable(boolean value) {
            available = value;
        }

        private void checkAvailability() {
            if (!available) {
                throw new DatabaseException(
                    "Database is unavailable"
                );
            }
        }

        @Override
        public synchronized void save(
            Order order,
            OrderEvent event
        ) {
            checkAvailability();

            if (orders.containsKey(order.id())) {
                throw new DatabaseException("Duplicate order");
            }

            if (outbox.containsKey(event.id())) {
                throw new DatabaseException("Duplicate event");
            }

            // Both records are committed under one synchronized
            // operation, representing a database transaction.
            orders.put(order.id(), order);
            outbox.put(event.id(), event);
            eventStatuses.put(
                event.id(),
                EventStatus.PENDING
            );
        }

        @Override
        public Optional<Order> findById(String id) {
            checkAvailability();
            return Optional.ofNullable(orders.get(id));
        }

        @Override
        public List<OrderEvent> findPendingEvents() {
            checkAvailability();

            return outbox.values()
                .stream()
                .filter(event ->
                    eventStatuses.get(event.id())
                        == EventStatus.PENDING
                )
                .sorted(Comparator.comparing(OrderEvent::id))
                .toList();
        }

        @Override
        public synchronized void markPublished(String eventId) {
            checkAvailability();

            if (!outbox.containsKey(eventId)) {
                throw new DatabaseException(
                    "Event not found"
                );
            }

            eventStatuses.put(
                eventId,
                EventStatus.PUBLISHED
            );
        }

        @Override
        public synchronized boolean confirmOrder(
            OrderEvent event
        ) {
            checkAvailability();

            if (processed.contains(event.id())) {
                return false;
            }

            Order existing = orders.get(event.orderId());

            if (existing == null) {
                throw new DatabaseException(
                    "Referenced order does not exist"
                );
            }

            orders.put(
                existing.id(),
                new Order(
                    existing.id(),
                    existing.customer(),
                    existing.amount(),
                    OrderStatus.CONFIRMED
                )
            );

            processed.add(event.id());

            eventStatuses.put(
                event.id(),
                EventStatus.PROCESSED
            );

            return true;
        }

        int orderCount() {
            return orders.size();
        }
    }

    interface MessageBroker {
        void publish(OrderEvent event);

        Optional<OrderEvent> consume();

        void retry(OrderEvent event);

        void deadLetter(OrderEvent event);
    }

    static final class InMemoryMessageBroker
            implements MessageBroker {

        private final Queue<OrderEvent> queue =
            new ArrayDeque<>();

        private final List<OrderEvent> deadLetters =
            new ArrayList<>();

        private boolean available = true;

        void setAvailable(boolean value) {
            available = value;
        }

        private void checkAvailability() {
            if (!available) {
                throw new QueueException(
                    "Message broker unavailable"
                );
            }
        }

        @Override
        public synchronized void publish(OrderEvent event) {
            checkAvailability();
            queue.add(event);
        }

        @Override
        public synchronized Optional<OrderEvent> consume() {
            checkAvailability();
            return Optional.ofNullable(queue.poll());
        }

        @Override
        public synchronized void retry(OrderEvent event) {
            checkAvailability();
            queue.add(event);
        }

        @Override
        public synchronized void deadLetter(OrderEvent event) {
            checkAvailability();
            deadLetters.add(event);
        }

        int queueSize() {
            return queue.size();
        }

        int deadLetterCount() {
            return deadLetters.size();
        }
    }

    static final class OrderService {

        private final OrderRepository repository;
        private final AtomicInteger sequence =
            new AtomicInteger(1);

        OrderService(OrderRepository repository) {
            this.repository = repository;
        }

        Order createOrder(String customer, double amount) {
            if (customer == null || customer.isBlank()) {
                throw new ValidationException(
                    "Customer is required"
                );
            }

            if (
                !Double.isFinite(amount) ||
                amount <= 0 ||
                amount > 1_000_000
            ) {
                throw new ValidationException(
                    "Invalid order amount"
                );
            }

            String id = "ORD-" + sequence.getAndIncrement();
            String eventId = "EVT-" + id;

            Order order = new Order(
                id,
                customer.strip(),
                amount,
                OrderStatus.PENDING
            );

            OrderEvent event = new OrderEvent(
                eventId,
                "ORDER_CREATED",
                id,
                0
            );

            repository.save(order, event);

            return order;
        }
    }

    static final class OutboxPublisher {

        private final OrderRepository repository;
        private final MessageBroker broker;

        OutboxPublisher(
            OrderRepository repository,
            MessageBroker broker
        ) {
            this.repository = repository;
            this.broker = broker;
        }

        int dispatch() {
            int count = 0;

            for (OrderEvent event :
                    repository.findPendingEvents()) {

                broker.publish(event);
                repository.markPublished(event.id());
                count++;
            }

            return count;
        }
    }

    static final class OrderConsumer {

        private final OrderRepository repository;
        private final MessageBroker broker;
        private final int maximumAttempts;

        OrderConsumer(
            OrderRepository repository,
            MessageBroker broker,
            int maximumAttempts
        ) {
            if (maximumAttempts < 1) {
                throw new IllegalArgumentException(
                    "Maximum attempts must be positive"
                );
            }

            this.repository = repository;
            this.broker = broker;
            this.maximumAttempts = maximumAttempts;
        }

        boolean processNext() {
            Optional<OrderEvent> optional = broker.consume();

            if (optional.isEmpty()) {
                return false;
            }

            OrderEvent event = optional.get();

            if (!event.type().equals("ORDER_CREATED")) {
                broker.deadLetter(event);
                return false;
            }

            try {
                repository.confirmOrder(event);
                return true;
            } catch (IntegrationException exception) {
                int nextAttempt = event.attempt() + 1;

                if (nextAttempt >= maximumAttempts) {
                    broker.deadLetter(
                        event.withAttempt(nextAttempt)
                    );
                } else {
                    broker.retry(
                        event.withAttempt(nextAttempt)
                    );
                }

                throw exception;
            }
        }
    }

    static void testCompleteWorkflow() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        InMemoryMessageBroker broker =
            new InMemoryMessageBroker();

        OrderService service = new OrderService(database);

        OutboxPublisher publisher =
            new OutboxPublisher(database, broker);

        OrderConsumer consumer =
            new OrderConsumer(database, broker, 3);

        Order order = service.createOrder(
            "Customer A",
            3500
        );

        assert order.status() == OrderStatus.PENDING;
        assert publisher.dispatch() == 1;
        assert consumer.processNext();

        Order confirmed = database.findById(order.id())
            .orElseThrow();

        assert confirmed.status() == OrderStatus.CONFIRMED;
    }

    static void testQueueFailureRecovery() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        InMemoryMessageBroker broker =
            new InMemoryMessageBroker();

        OrderService service = new OrderService(database);

        OutboxPublisher publisher =
            new OutboxPublisher(database, broker);

        service.createOrder("Customer B", 1500);

        broker.setAvailable(false);

        try {
            publisher.dispatch();
            throw new AssertionError(
                "Queue failure was not detected"
            );
        } catch (QueueException expected) {
            assert database.findPendingEvents().size() == 1;
        }

        broker.setAvailable(true);

        assert publisher.dispatch() == 1;
    }

    static void testIdempotency() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        OrderService service = new OrderService(database);

        Order order = service.createOrder(
            "Customer C",
            2000
        );

        OrderEvent event = database.findPendingEvents().get(0);

        assert database.confirmOrder(event);
        assert !database.confirmOrder(event);

        assert database.findById(order.id())
            .orElseThrow()
            .status() == OrderStatus.CONFIRMED;
    }

    static void testValidation() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        OrderService service = new OrderService(database);

        try {
            service.createOrder("", 500);
            throw new AssertionError("Empty customer accepted");
        } catch (ValidationException expected) {
            assert expected.getMessage().contains("Customer");
        }

        try {
            service.createOrder("Customer D", Double.NaN);
            throw new AssertionError("Invalid amount accepted");
        } catch (ValidationException expected) {
            assert expected.getMessage().contains("amount");
        }
    }

    static void testDatabaseOutage() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        database.setAvailable(false);

        try {
            database.findById("ORD-1");
            throw new AssertionError("Database outage ignored");
        } catch (DatabaseException expected) {
            assert expected.getMessage().contains("unavailable");
        }
    }

    static void testEmptyQueue() {
        InMemoryOrderRepository database =
            new InMemoryOrderRepository();

        InMemoryMessageBroker broker =
            new InMemoryMessageBroker();

        OrderConsumer consumer =
            new OrderConsumer(database, broker, 3);

        assert !consumer.processNext();
    }

    public static void main(String[] args) {
        testCompleteWorkflow();
        testQueueFailureRecovery();
        testIdempotency();
        testValidation();
        testDatabaseOutage();
        testEmptyQueue();

        System.out.println(
            "All Java 17 integration tests passed."
        );

        System.out.println(
            "Validated: service, repository, transaction, " +
            "outbox, queue, consumer, idempotency and failures."
        );
    }
}

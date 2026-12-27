#ifndef OAK_VARIANT_H_7Q2KX4ZM
#define OAK_VARIANT_H_7Q2KX4ZM

#include <memory>
#include <type_traits>
#include <utility>
#include <variant>

// What TextMate used of boost::variant, on top of std::variant: get() that
// returns a pointer, visitors with a fixed result type, and a wrapper for
// alternatives that are not complete where the variant is declared.

namespace oak
{
	// An alternative held through a pointer, so that it can be an incomplete
	// type where the variant is declared. It copies the value, as boost's did.
	template <typename T>
	struct recursive_wrapper
	{
		recursive_wrapper () : _value(std::make_unique<T>()) { }
		recursive_wrapper (T const& value) : _value(std::make_unique<T>(value)) { }
		recursive_wrapper (T&& value) : _value(std::make_unique<T>(std::move(value))) { }
		recursive_wrapper (recursive_wrapper const& rhs) : _value(std::make_unique<T>(rhs.get())) { }
		recursive_wrapper (recursive_wrapper&& rhs) : _value(std::make_unique<T>(std::move(rhs.get()))) { }
		~recursive_wrapper () = default;

		recursive_wrapper& operator= (recursive_wrapper const& rhs) { get() = rhs.get(); return *this; }
		recursive_wrapper& operator= (recursive_wrapper&& rhs)      { get() = std::move(rhs.get()); return *this; }

		T& get ()             { return *_value; }
		T const& get () const { return *_value; }

	private:
		std::unique_ptr<T> _value;
	};

	// Visitors say what they return, as boost's static_visitor did.
	template <typename R = void>
	struct static_visitor
	{
		typedef R result_type;
	};

	namespace variant_detail
	{
		template <typename T> T& unwrap (T& value)                                    { return value; }
		template <typename T> T const& unwrap (T const& value)                        { return value; }
		template <typename T> T& unwrap (recursive_wrapper<T>& value)                 { return value.get(); }
		template <typename T> T const& unwrap (recursive_wrapper<T> const& value)     { return value.get(); }

		// A type derived from std::variant (plist::any_t), as its base.
		template <typename... Ts> std::variant<Ts...>& as_variant (std::variant<Ts...>& value)             { return value; }
		template <typename... Ts> std::variant<Ts...> const& as_variant (std::variant<Ts...> const& value) { return value; }

		template <typename T, typename = void> struct visitor_result               { static constexpr bool fixed = false; };
		template <typename T> struct visitor_result<T, std::void_t<typename T::result_type>> { static constexpr bool fixed = true; typedef typename T::result_type type; };
	}

	// A pointer to the value if the variant holds a T (or a recursive_wrapper<T>), else NULL.
	template <typename T, typename... Ts>
	T* get (std::variant<Ts...>* value)
	{
		typedef std::remove_const_t<T> U;
		if constexpr((std::is_same_v<U, Ts> || ...))
		{
			return std::get_if<U>(value);
		}
		else
		{
			static_assert((std::is_same_v<recursive_wrapper<U>, Ts> || ...), "the variant has no such alternative");
			recursive_wrapper<U>* wrapper = std::get_if<recursive_wrapper<U>>(value);
			return wrapper ? &wrapper->get() : nullptr;
		}
	}

	template <typename T, typename... Ts>
	T const* get (std::variant<Ts...> const* value)
	{
		return get<T>(const_cast<std::variant<Ts...>*>(value));
	}

	// The value if the variant holds a T, else it throws std::bad_variant_access.
	template <typename T, typename... Ts>
	T& get (std::variant<Ts...>& value)
	{
		if(T* res = get<T>(&value))
			return *res;
		throw std::bad_variant_access();
	}

	template <typename T, typename... Ts>
	T const& get (std::variant<Ts...> const& value)
	{
		if(T const* res = get<T>(&value))
			return *res;
		throw std::bad_variant_access();
	}

	// Calls the visitor with the values of the variants, unwrapped, and gives
	// what it returns as its result_type, when it has one.
	template <typename Visitor, typename... Variants>
	decltype(auto) visit (Visitor&& visitor, Variants&&... values)
	{
		typedef variant_detail::visitor_result<std::decay_t<Visitor>> result;
		if constexpr(result::fixed)
		{
			return std::visit([&](auto&&... args) -> typename result::type {
				return visitor(variant_detail::unwrap(args)...);
			}, variant_detail::as_variant(values)...);
		}
		else
		{
			return std::visit([&](auto&&... args) -> decltype(auto) {
				return visitor(variant_detail::unwrap(args)...);
			}, variant_detail::as_variant(values)...);
		}
	}

} /* oak */

#endif /* end of include guard: OAK_VARIANT_H_7Q2KX4ZM */
